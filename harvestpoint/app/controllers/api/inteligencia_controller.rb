module Api
  class InteligenciaController < ApplicationController
    before_action :authenticate_user!

    # GET /api/inteligencia/saude
    # Verifica disponibilidade do microsserviço Python (Backend-IA).
    def saude
      dados = IaClient.saude
      render json: { status: "ok", ia: dados }, status: :ok
    rescue IaClient::IndisponivelErro => e
      render json: {
        status: "indisponivel",
        error: "ia_service_unavailable",
        message: e.message
      }, status: :service_unavailable
    end

    # GET /api/inteligencia/analise
    # Parâmetros opcionais: propriedade_id, cultura_id, lote_id, dias, data_inicio, data_fim, modo=sintetico
    def analise
      return render_not_found if filtro_invalido?

      filtros = {
        propriedade_id: params[:propriedade_id],
        cultura_id: params[:cultura_id],
        lote_id: params[:lote_id],
        dias: params[:dias],
        data_inicio: params[:data_inicio],
        data_fim: params[:data_fim]
      }

      resultado =
        if params[:modo].to_s == "sintetico"
          IaClient.demo_sintetico(filtros)
        else
          payload = AnalisePayloadBuilder.new(usuario: current_user, filtros: filtros).construir
          IaClient.analise_completa(payload)
        end

      render json: { data: resultado }, status: :ok
    rescue IaClient::IndisponivelErro => e
      render json: {
        error: "ia_service_unavailable",
        message: e.message
      }, status: :service_unavailable
    end

    private

    def filtro_invalido?
      if params[:propriedade_id].present?
        return true unless current_user.propriedades_visiveis.exists?(id: params[:propriedade_id])
      end

      if params[:lote_id].present?
        return true unless current_user.lotes_visiveis.exists?(id: params[:lote_id])
      end

      false
    end
  end
end
