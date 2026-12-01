module Api
  class LeiturasController < ApplicationController
    include DispositivoAutorizado

    before_action :authenticate_user!, except: %i[create]
    before_action :autorizar_dispositivo!, only: %i[create]

    rate_limit to: 120, within: 1.minute, only: :create, by: -> { request.remote_ip },
      store: LIMITE_TENTATIVAS_STORE, with: -> { render_muitas_tentativas }

    # data_hora inválida (ex.: "2026-13-40") não deve virar erro 500
    rescue_from ArgumentError, with: :render_bad_request

    def index
      leituras = LeituraSensor.includes(sensor: { lote: [:propriedade, { historico_cultivos: :cultura }] })
                             .where(sensor_id: current_user.sensores_visiveis.select(:id))
                             .order(data_hora: :desc)

      if params[:sensor_id].present?
        leituras = leituras.where(sensor_id: params[:sensor_id])
      end

      if params[:lote_id].present?
        leituras = leituras.joins(:sensor).where(sensores: { lote_id: params[:lote_id] })
      end

      if params[:format] == "csv" || request.format.csv?
        leituras = leituras.limit(1000)
        lines = [ "ID;Sensor (MAC);Lote;Propriedade;Temperatura (°C);Umidade (%);Data/Hora" ]
        leituras.each do |l|
          lines << [ l.id, l.sensor&.codigo, l.sensor&.lote&.nome, l.sensor&.lote&.propriedade&.nome,
                     l.temperatura.to_f, l.umidade.to_f, l.data_hora&.strftime("%d/%m/%Y %H:%M:%S") ].map { |v| celula_csv(v) }.join(";")
        end
        csv_data = lines.join("\n")

        send_data csv_data, filename: "leituras_harvestpoint_#{Date.current}.csv", type: "text/csv; charset=utf-8"
        return
      end

      # teto de 1000: sem ele, ?limit=10000000 fazia o servidor montar uma resposta gigante
      limit = params[:limit].present? ? params[:limit].to_i.clamp(1, 1000) : 100
      total = leituras.count
      leituras = leituras.limit(limit)

      render json: {
        total: total,
        data: leituras.map(&:as_json_public)
      }, status: :ok
    end

    # GET /api/leituras/diario?dias=7 — resumo por dia (média, mínima, máxima e quantidade
    # de leituras), no fuso do Vale do São Francisco. Só leitura; as outras rotas não mudam.
    # Respeita os sensores que o usuário pode ver (sensores_visiveis).
    FUSO_VALE = "America/Recife"

    def diario
      dias = params[:dias].to_i.clamp(1, 90)
      inicio = Time.current.in_time_zone(FUSO_VALE).beginning_of_day - (dias - 1).days
      base = LeituraSensor.where(sensor_id: current_user.sensores_visiveis.select(:id))
                          .where("leitura_sensores.data_hora >= ?", inicio)
      base = base.joins(:sensor).where(sensores: { lote_id: params[:lote_id] }) if params[:lote_id].present?

      dia = Arel.sql("DATE((leitura_sensores.data_hora AT TIME ZONE 'UTC') AT TIME ZONE '#{FUSO_VALE}')")
      linhas = base.group(dia).order(dia).pluck(
        dia,
        Arel.sql("AVG(leitura_sensores.temperatura)"), Arel.sql("MIN(leitura_sensores.temperatura)"), Arel.sql("MAX(leitura_sensores.temperatura)"),
        Arel.sql("AVG(leitura_sensores.umidade)"), Arel.sql("MIN(leitura_sensores.umidade)"), Arel.sql("MAX(leitura_sensores.umidade)"),
        Arel.sql("COUNT(*)")
      )

      render json: {
        dias: dias,
        inicio: inicio.to_date.iso8601,
        data: linhas.map do |d, t_med, t_min, t_max, u_med, u_min, u_max, n|
          {
            dia: d.to_date.iso8601,
            temperatura_media: t_med.to_f.round(1), temperatura_min: t_min.to_f.round(1), temperatura_max: t_max.to_f.round(1),
            umidade_media: u_med.to_f.round(1), umidade_min: u_min.to_f.round(1), umidade_max: u_max.to_f.round(1),
            leituras: n.to_i
          }
        end
      }, status: :ok
    end

    # GET /api/leituras/horario?horas=24 — resumo por hora das últimas `horas` horas ATÉ a
    # última leitura recebida (assim o gráfico não fica vazio quando o sensor está parado).
    # Mesmos campos do diário; `fim` diz até quando vai a janela.
    def horario
      # passo = tamanho do bloco em horas (1, 2, 3, 4, 6, 8, 12 ou 24; blocos alinhados ao dia).
      # 24 h usa passo 1; 7 dias usa passo 3; 30 dias usa passo 12.
      passo = params[:passo].to_i
      passo = 1 unless [1, 2, 3, 4, 6, 8, 12, 24].include?(passo)
      horas = params[:horas].to_i.clamp(passo, 720)
      horas -= horas % passo
      base = LeituraSensor.where(sensor_id: current_user.sensores_visiveis.select(:id))
      base = base.joins(:sensor).where(sensores: { lote_id: params[:lote_id] }) if params[:lote_id].present?
      ultima = base.maximum(:data_hora)
      return render(json: { horas: horas, passo: passo, inicio: nil, fim: nil, data: [] }, status: :ok) if ultima.nil?

      fim = ultima.in_time_zone(FUSO_VALE).beginning_of_hour
      fim -= (fim.hour % passo).hours
      inicio = fim - (horas - passo).hours
      local = "((leitura_sensores.data_hora AT TIME ZONE 'UTC') AT TIME ZONE '#{FUSO_VALE}')"
      hora = Arel.sql("DATE_TRUNC('day', #{local}) + (FLOOR(EXTRACT(HOUR FROM #{local}) / #{passo}) * #{passo}) * INTERVAL '1 hour'")
      linhas = base.where("leitura_sensores.data_hora >= ?", inicio).group(hora).order(hora).pluck(
        hora,
        Arel.sql("AVG(leitura_sensores.temperatura)"), Arel.sql("MIN(leitura_sensores.temperatura)"), Arel.sql("MAX(leitura_sensores.temperatura)"),
        Arel.sql("AVG(leitura_sensores.umidade)"), Arel.sql("MIN(leitura_sensores.umidade)"), Arel.sql("MAX(leitura_sensores.umidade)"),
        Arel.sql("COUNT(*)")
      )

      render json: {
        horas: horas,
        passo: passo,
        inicio: inicio.strftime("%Y-%m-%dT%H:00"),
        fim: fim.strftime("%Y-%m-%dT%H:00"),
        data: linhas.map do |h, t_med, t_min, t_max, u_med, u_min, u_max, n|
          {
            hora: h.strftime("%Y-%m-%dT%H:00"),
            temperatura_media: t_med.to_f.round(1), temperatura_min: t_min.to_f.round(1), temperatura_max: t_max.to_f.round(1),
            umidade_media: u_med.to_f.round(1), umidade_min: u_min.to_f.round(1), umidade_max: u_max.to_f.round(1),
            leituras: n.to_i
          }
        end
      }, status: :ok
    end

    def create
      # Permite envio direto para /api/leituras tanto de simuladores quanto de ESP-32
      sensor_id = params[:sensor_id]
      codigo = params[:codigo] || params[:sensor_codigo]

      sensor = if sensor_id.present?
                 sensores_do_dispositivo.find_by(id: sensor_id)
               elsif codigo.present?
                 sensores_do_dispositivo.find_by(codigo: codigo)
               else
                 sensores_do_dispositivo.order(:id).first
               end

      unless sensor
        return render json: { error: "sensor_not_found", message: "Sensor não especificado ou não encontrado" }, status: :not_found
      end

      temp = LeituraSensor.numero(params[:temperatura] || params[:temp])
      umid = LeituraSensor.numero(params[:umidade] || params[:umid])
      data_hora = params[:data_hora].present? ? Time.zone.parse(params[:data_hora].to_s) : Time.current

      if params[:data_hora].present? && data_hora && (repetida = sensor.leitura_sensores.find_by(data_hora: data_hora))
        return render json: { data: repetida.as_json_public, message: "Leitura já registrada", status: "duplicada" }, status: :ok
      end

      leitura = sensor.leitura_sensores.new(
        temperatura: temp,
        umidade: umid,
        data_hora: data_hora
      )

      if leitura.save
        render json: {
          data: leitura.as_json_public,
          message: "Leitura registrada com sucesso",
          alertas_gerados: sensor.alertas.where(data_hora: data_hora).map(&:as_json_public)
        }, status: :created
      else
        render_validation_errors(leitura)
      end
    end

    private

    # Nomes digitados pelo usuário (lote, fazenda) vão para o Excel: um texto começando com
    # = + - @ viraria fórmula. Prefixa com apóstrofo e coloca entre aspas quando precisa.
    def celula_csv(valor)
      texto = valor.to_s
      texto = "'#{texto}" if texto.match?(/\A[=+\-@\t\r]/) && !valor.is_a?(Numeric)
      texto.match?(/[;"\n]/) ? "\"#{texto.gsub('"', '""')}\"" : texto
    end
  end
end
