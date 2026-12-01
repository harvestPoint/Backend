module Api
  # GET /api/logistica
  # Como manga e uva saem do Brasil: modal de transporte e porto/aeroporto de saída
  # (dados oficiais do Comex Stat, últimos 24 meses).
  class LogisticaController < ApplicationController
    before_action :authenticate_user!

    def index
      produtos = ComexStat::PRODUTOS.keys.map do |chave|
        resultado = ComexStat.logistica(chave)
        resultado[:dados].merge("fonte" => resultado[:fonte], "atualizado_em" => resultado[:atualizado_em])
      rescue ApiExterna::Erro => e
        { "produto" => ComexStat::PRODUTOS[chave][:nome], "erro" => "Comex Stat indisponível: #{e.message}" }
      end

      render json: { data: produtos }, status: :ok
    end
  end
end
