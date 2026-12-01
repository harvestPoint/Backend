module Api
  class LotesController < ApplicationController
    # Sem isto o Rails copia para params[:lote] só as colunas da tabela (nome, area,
    # propriedade_id). Quando o front manda propriedade_id, params[:lote] fica
    # "presente" e cultura/data_plantio/status (que não são colunas) eram ignorados.
    # Quem quiser mandar aninhado em { lote: {...} } continua funcionando.
    wrap_parameters false
    include SalvaContorno

    before_action :authenticate_user!
    before_action :somente_tecnico!, only: :contorno
    before_action :set_lote, only: %i[show update destroy contorno]

    # PATCH /api/lotes/:id/contorno  { contorno: [[lat, lon], ...] | null, atualizar_area: bool }
    def contorno
      salvar_contorno(@lote, :area)
    end

    def index
      lotes = user_lotes_scope.includes(:propriedade, :sensores, historico_cultivos: :cultura).order(:nome)
      render json: { data: Lote.preparar_lista(lotes).map(&:as_json_public) }, status: :ok
    end

    def show
      # Busca direto nas tabelas de leitura/alerta. A versão anterior fazia joins nos
      # sensores e depois pegava todas as leituras de cada linha, repetindo registros.
      sensor_ids = @lote.sensores.select(:id)
      ultimas_leituras = LeituraSensor.includes(:sensor).where(sensor_id: sensor_ids).order(data_hora: :desc).limit(20)
      alertas_recentes = Alerta.includes(:sensor).where(sensor_id: sensor_ids).order(data_hora: :desc).limit(10)

      render json: {
        data: @lote.as_json_public.merge(
          sensores: @lote.sensores.map(&:as_json_public),
          alertas_recentes: alertas_recentes.map(&:as_json_public),
          leituras: ultimas_leituras.map(&:as_json_public),
          recomendacoes: @lote.recomendacao_colheitas.order(data_atualizacao: :desc).map(&:as_json_public)
        )
      }, status: :ok
    end

    def create
      propriedade = resolve_propriedade
      unless propriedade
        return render json: {
          error: "propriedade_missing",
          message: "Nenhuma propriedade encontrada ou informada para o lote"
        }, status: :unprocessable_content
      end

      nome = params[:nome].presence || params[:codigo].presence || params.dig(:lote, :nome) || params.dig(:lote, :codigo)
      area = params[:area].presence || params[:area_ha].presence || params.dig(:lote, :area) || params.dig(:lote, :area_ha)

      if area.is_a?(String)
        area = area.tr(",", ".").to_f
      end

      erro_sensor = sensor_de_outra_conta
      return render_sensor_indisponivel(erro_sensor) if erro_sensor

      lote = propriedade.lotes.new(
        nome: nome,
        area: area
      )

      if lote.save
        # Vincula Cultura via HistoricoCultivo se informada
        vincular_cultura(lote)

        # Vincula Sensor se informado
        vincular_sensor(lote)

        render json: { data: lote.as_json_public }, status: :created
      else
        render_validation_errors(lote)
      end
    end

    def update
      p_params = lote_update_params
      if p_params[:propriedade_id].present? && !current_user.propriedades_visiveis.exists?(id: p_params[:propriedade_id])
        return render json: {
          error: "invalid_data",
          message: "Propriedade inexistente ou de outra conta",
          fields: { propriedade_id: ["Escolha uma das suas propriedades"] }
        }, status: :unprocessable_content
      end

      erro_sensor = sensor_de_outra_conta
      return render_sensor_indisponivel(erro_sensor) if erro_sensor

      if @lote.update(p_params)
        source = params[:lote].present? ? params[:lote] : params
        @lote.status = source[:status] if source[:status].present?
        vincular_cultura(@lote) if source[:cultura].present? || source[:data_plantio].present?
        vincular_sensor(@lote) if source[:sensor_vinculado].present? || source[:sensor_codigo].present?

        # recarrega para devolver exatamente o que ficou gravado no banco
        render json: { data: @lote.reload.as_json_public }, status: :ok
      else
        render_validation_errors(@lote)
      end
    end

    def destroy
      @lote.destroy!
      render json: { data: {}, message: "Lote excluído" }, status: :ok
    end

    private

    def user_lotes_scope
      current_user.lotes_visiveis
    end

    def set_lote
      @lote = user_lotes_scope.find(params[:id])
    end

    def resolve_propriedade
      source = params[:lote].present? ? params[:lote] : params

      if source[:propriedade_id].present?
        # Só propriedades que o usuário enxerga (técnico: todas; produtor: as dele)
        current_user.propriedades_visiveis.find_by(id: source[:propriedade_id])
      elsif source[:propriedade].present?
        nome_prop = source[:propriedade].to_s.strip
        current_user.propriedades.find_or_create_by!(nome: nome_prop) do |p|
          p.municipio = "Petrolina - PE"
          p.latitude = -9.3891
          p.longitude = -40.5027
          p.area_total = 100.00
        end
      else
        current_user.propriedades.first || current_user.propriedades.create!(
          nome: "Propriedade Principal",
          municipio: "Petrolina - PE",
          latitude: -9.3891,
          longitude: -40.5027,
          area_total: 100.00
        )
      end
    end

    def lote_update_params
      source = params[:lote].present? ? params.require(:lote) : params
      res = {}
      res[:nome] = source[:nome] || source[:codigo] if source[:nome].present? || source[:codigo].present?
      if source[:area].present? || source[:area_ha].present?
        raw_area = source[:area] || source[:area_ha]
        res[:area] = raw_area.is_a?(String) ? raw_area.tr(",", ".").to_f : raw_area.to_f
      end
      res[:propriedade_id] = source[:propriedade_id] if source[:propriedade_id].present?
      res
    end

    def vincular_cultura(lote)
      source = params[:lote].present? ? params[:lote] : params
      nome_cultura = (source[:cultura].presence || source[:variedade]).to_s.strip
      data_plantio = source[:data_plantio].presence || Date.current
      status_cult = source[:status].presence || "ATIVO"

      return if nome_cultura.blank?

      cultura = Cultura.where("LOWER(nome) = ?", nome_cultura.downcase).first ||
                Cultura.create!(
                  nome: nome_cultura,
                  ciclo_medio_dias: 120,
                  temperatura_min: 22.0,
                  temperatura_max: 35.0,
                  umidade_min: 40.0,
                  umidade_max: 70.0
                )

      hist = lote.historico_ativo || lote.historico_cultivos.new
      hist.cultura = cultura
      hist.data_plantio = data_plantio
      hist.status = HistoricoCultivo.normalizar_status(status_cult)
      hist.save!
    end

    # Devolve o código se o sensor informado já pertence a um lote de outra conta
    # (antes ele era "roubado" e passava para o lote de quem digitou o código).
    def sensor_de_outra_conta
      source = params[:lote].present? ? params[:lote] : params
      codigo = (source[:sensor_vinculado].presence || source[:sensor_codigo]).to_s.strip
      return nil if codigo.blank?

      existente = Sensor.find_by("LOWER(codigo) = ?", codigo.downcase)
      return nil if existente.nil? || current_user.sensores_visiveis.exists?(id: existente.id)

      codigo
    end

    def render_sensor_indisponivel(codigo)
      render json: {
        error: "invalid_data",
        message: "O sensor #{codigo} já está cadastrado em outra conta",
        fields: { sensor_vinculado: ["Sensor já cadastrado em outra conta"] }
      }, status: :unprocessable_content
    end

    def vincular_sensor(lote)
      source = params[:lote].present? ? params[:lote] : params
      codigo_sensor = (source[:sensor_vinculado].presence || source[:sensor_codigo]).to_s.strip
      return if codigo_sensor.blank?

      sensor = current_user.sensores_visiveis.find_by("LOWER(codigo) = ?", codigo_sensor.downcase)
      if sensor
        sensor.update!(lote_id: lote.id)
      else
        lote.sensores.create!(
          codigo: codigo_sensor,
          status: "ATIVO"
        )
      end
    end
  end
end
