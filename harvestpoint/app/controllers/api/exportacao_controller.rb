module Api
  # GET /api/exportacao
  # Junta dados oficiais de exportação (Comex Stat) com as janelas de colheita
  # dos lotes do usuário, para dizer se a colheita cai nos meses de maior demanda.
  class ExportacaoController < ApplicationController
    before_action :authenticate_user!

    def index
      produtos = ComexStat::PRODUTOS.keys.map do |chave|
        resultado = ComexStat.exportacao(chave)
        resultado[:dados].merge("fonte" => resultado[:fonte], "atualizado_em" => resultado[:atualizado_em])
      rescue ApiExterna::Erro => e
        { "produto" => ComexStat::PRODUTOS[chave][:nome], "erro" => "Comex Stat indisponível: #{e.message}" }
      end

      render json: { data: produtos, minhas_janelas: minhas_janelas(produtos) }, status: :ok
    end

    private

    def minhas_janelas(produtos)
      recs = RecomendacaoColheita.includes(lote: :propriedade)
                                 .where(lote_id: current_user.lotes_visiveis.select(:id))
                                 .where.not(status: "REJEITADA")
                                 .order(:data_inicio)

      # a mesma janela pode ter sido gerada mais de uma vez: mostra só uma por lote e período
      recs = recs.to_a.uniq { |r| [r.lote_id, r.data_inicio, r.data_fim] }

      recs.map do |r|
        json = r.as_json_public
        produto = produtos.find { |p| json[:cultura].to_s.downcase.include?(p["produto"].to_s.downcase) }
        pico = Array(produto && produto["meses_pico"])
        meses = (r.data_inicio..r.data_fim).map(&:month).uniq
        json.merge(
          produto_exportacao: produto && produto["produto"],
          meses_colheita: meses,
          em_alta_demanda: pico.any? && meses.any? { |m| pico.include?(m) }
        )
      end
    end
  end
end
