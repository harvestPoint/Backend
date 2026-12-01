module Api
  class MercadoController < ApplicationController
    before_action :authenticate_user!
    # as cotações são vistas por todos; só o técnico registra
    before_action :somente_tecnico!, only: :create

    # GET /api/mercado
    # - data / resumo_culturas: cotações registradas no próprio sistema (tabela preco_mercados)
    # - dolar: PTAX oficial do Banco Central
    # - exportacao: preço médio de exportação (US$/kg e R$/kg) do Comex Stat
    def index
      precos = PrecoMercado.includes(:cultura).order(data_cotacao: :desc).to_a
      ultima_por_cultura = precos.group_by(&:cultura_id).transform_values(&:first)
      dolar = buscar_dolar

      render json: {
        data: precos.map(&:as_json_public),
        resumo_culturas: Cultura.order(:nome).map do |c|
          ultima = ultima_por_cultura[c.id]
          {
            cultura_id: c.id,
            cultura_nome: c.nome,
            preco_medio: ultima&.preco_medio&.to_f || 0.0,
            moeda: ultima&.moeda || "BRL",
            data_cotacao: ultima&.data_cotacao&.to_s
          }
        end,
        dolar: dolar,
        exportacao: precos_exportacao(dolar)
      }, status: :ok
    end

    def create
      cultura_id = params[:cultura_id]
      preco = params[:preco_medio].to_s.tr(",", ".").to_f
      moeda = params[:moeda].presence || "BRL"
      data = params[:data_cotacao].presence || Date.current

      cotacao = PrecoMercado.new(
        cultura_id: cultura_id,
        preco_medio: preco,
        moeda: moeda.to_s.upcase,
        data_cotacao: data
      )

      # antes era create!: cultura inexistente ou preço zero viravam erro 500
      if cotacao.save
        render json: { data: cotacao.as_json_public, message: "Cotação registrada com sucesso" }, status: :created
      else
        render_validation_errors(cotacao)
      end
    end

    private

    def buscar_dolar
      r = CotacaoDolar.atual
      r[:dados].merge("fonte" => r[:fonte], "atualizado_em" => r[:atualizado_em])
    rescue ApiExterna::Erro => e
      { "erro" => "Banco Central indisponível: #{e.message}" }
    end

    def precos_exportacao(dolar)
      venda = dolar["venda"]
      ComexStat::PRODUTOS.keys.map do |chave|
        r = ComexStat.exportacao(chave)
        usd = r[:dados]["preco_medio_usd_kg"]
        {
          produto: ComexStat::PRODUTOS[chave][:nome],
          preco_usd_kg: usd,
          preco_brl_kg: usd && venda ? (usd * venda).round(2) : nil,
          total_kg_12m: r[:dados]["total_kg_12m"],
          fonte: r[:fonte],
          atualizado_em: r[:atualizado_em]
        }
      rescue ApiExterna::Erro => e
        { produto: ComexStat::PRODUTOS[chave][:nome], erro: "Comex Stat indisponível: #{e.message}" }
      end
    end
  end
end
