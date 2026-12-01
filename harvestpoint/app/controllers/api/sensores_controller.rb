module Api
  class SensoresController < ApplicationController
    include DispositivoAutorizado

    # data_hora inválida (ex.: "2026-13-40") não deve virar erro 500
    rescue_from ArgumentError, with: :render_bad_request

    before_action :authenticate_user!, except: %i[leitura]
    before_action :autorizar_dispositivo!, only: %i[leitura]
    before_action :somente_tecnico!, only: :posicao
    before_action :set_sensor, only: %i[show update destroy posicao]

    # PATCH /api/sensores/:id/posicao  { latitude, longitude } — null nos dois volta para o centro do lote
    def posicao
      corpo = request.request_parameters
      lat, lon = corpo["latitude"], corpo["longitude"]
      if (lat.nil? && lon.nil?) || [lat, lon].all? { |v| v.is_a?(Numeric) }
        @sensor.assign_attributes(latitude: lat, longitude: lon)
        if @sensor.save
          render json: { data: @sensor.as_json_public.merge(dentro_do_lote: @sensor.dentro_do_lote?), message: lat ? "Posição salva" : "Posição apagada" }, status: :ok
        else
          render_validation_errors(@sensor)
        end
      else
        render json: { error: "invalid_data", message: "Posição inválida", fields: { posicao: ["Envie latitude e longitude em números"] } }, status: :unprocessable_content
      end
    end

    # um ESP32 manda uma leitura a cada poucos segundos; isto barra só abuso
    rate_limit to: 120, within: 1.minute, only: :leitura, by: -> { request.remote_ip },
      store: LIMITE_TENTATIVAS_STORE, with: -> { render_muitas_tentativas }

    def index
      sensores = current_user.sensores_visiveis.includes(:lote, :alertas).order(:codigo)
      if params[:lote_id].present?
        sensores = sensores.where(lote_id: params[:lote_id])
      end
      if params[:status].present?
        sensores = sensores.where(status: params[:status].upcase)
      end

      render json: { data: sensores.map(&:as_json_public) }, status: :ok
    end

    def show
      ultimas = @sensor.leitura_sensores.order(data_hora: :desc).limit(30)
      render json: {
        data: @sensor.as_json_public.merge(
          leituras_recentes: ultimas.map(&:as_json_public),
          alertas: @sensor.alertas.order(data_hora: :desc).map(&:as_json_public)
        )
      }, status: :ok
    end

    def create
      return render_lote_invalido unless lote_permitido?(sensor_params[:lote_id])

      sensor = Sensor.new(sensor_params)
      if sensor.save
        render json: { data: sensor.as_json_public, message: "Sensor cadastrado com sucesso" }, status: :created
      else
        render_validation_errors(sensor)
      end
    end

    def update
      if sensor_params.key?(:lote_id) && !lote_permitido?(sensor_params[:lote_id])
        return render_lote_invalido
      end

      if @sensor.update(sensor_params)
        render json: { data: @sensor.as_json_public, message: "Sensor atualizado com sucesso" }, status: :ok
      else
        render_validation_errors(@sensor)
      end
    end

    def destroy
      @sensor.destroy!
      render json: { data: {}, message: "Sensor removido com sucesso" }, status: :ok
    end

    # Endpoint para recepção de telemetria do ESP-32
    # POST /api/sensores/leitura
    # POST /api/sensores/:codigo/leituras
    def leitura
      codigo = params[:codigo].presence || params[:mac].presence || params[:sensor_codigo].presence
      sensor_id = params[:sensor_id].presence || params[:id].presence

      sensor = if codigo.present?
                 sensores_do_dispositivo.find_by(codigo: codigo)
               elsif sensor_id.present?
                 sensores_do_dispositivo.find_by(id: sensor_id)
               end

      if sensor.nil? && !autocadastro_de_sensor?
        return render json: { error: "sensor_not_found", message: "Sensor não cadastrado" }, status: :not_found
      end

      # Se o sensor ainda não existir, auto-cadastra no primeiro lote para facilitar testes no campo
      # (só fora de produção; ver DispositivoAutorizado#autocadastro_de_sensor?)
      unless sensor
        lote = Lote.first || Propriedade.first&.lotes&.create!(nome: "Lote Geral", area: 50.0)
        unless lote
          prop = Propriedade.create!(
            usuario: Usuario.first,
            nome: "Propriedade Padrão",
            municipio: "Petrolina - PE",
            latitude: -9.3891,
            longitude: -40.5027,
            area_total: 100.00
          )
          lote = prop.lotes.create!(nome: "Lote Geral", area: 50.0)
        end

        sensor = Sensor.create!(
          codigo: codigo.presence || "ESP32-#{SecureRandom.hex(4).upcase}",
          lote: lote,
          status: "ATIVO"
        )
      end

      # Parser de temperatura e umidade com suporte a vírgula ou ponto
      raw_temp = params[:temperatura] || params[:temp]
      raw_umid = params[:umidade] || params[:umid] || params[:humidity]

      if raw_temp.blank? || raw_umid.blank?
        return render json: {
          error: "missing_telemetry",
          message: "Parâmetros 'temperatura' e 'umidade' são obrigatórios"
        }, status: :bad_request
      end

      # texto que não é número vira nil e a validação recusa (antes "abc" virava 0 °C)
      temp = LeituraSensor.numero(raw_temp)
      umid = LeituraSensor.numero(raw_umid)
      data_hora = params[:data_hora].present? ? Time.zone.parse(params[:data_hora].to_s) : Time.current

      # o dispositivo reenviou a mesma leitura (ex.: não recebeu a resposta): não grava de novo
      if params[:data_hora].present? && data_hora && (repetida = sensor.leitura_sensores.find_by(data_hora: data_hora))
        return render json: { status: "duplicada", message: "Leitura já registrada", data: { leitura: repetida.as_json_public, alertas_gerados: [] } }, status: :ok
      end

      leitura = sensor.leitura_sensores.new(
        temperatura: temp,
        umidade: umid,
        data_hora: data_hora
      )

      if leitura.save
        # Coleta alertas gerados por esta leitura
        novos_alertas = sensor.alertas.where(data_hora: data_hora).map(&:as_json_public)

        render json: {
          status: "success",
          message: "Leitura do sensor ESP-32 registrada com sucesso",
          data: {
            leitura: leitura.as_json_public,
            alertas_gerados: novos_alertas
          }
        }, status: :created
      else
        render_validation_errors(leitura)
      end
    end

    private

    def set_sensor
      @sensor = current_user.sensores_visiveis.find(params[:id])
    end

    def sensor_params
      source = params[:sensor].present? ? params.require(:sensor) : params
      permitted = source.permit(:codigo, :lote_id, :status)
      permitted[:status] = permitted[:status].to_s.upcase if permitted[:status].present?
      permitted
    end

    # O sensor só pode ir para um lote que o usuário enxerga (não para o lote de outra conta).
    def lote_permitido?(lote_id)
      lote_id.present? && current_user.lotes_visiveis.exists?(id: lote_id)
    end

    def render_lote_invalido
      render json: {
        error: "invalid_data",
        message: "Escolha um lote válido para o sensor",
        fields: { lote_id: ["Lote inexistente ou de outra conta"] }
      }, status: :unprocessable_content
    end
  end
end
