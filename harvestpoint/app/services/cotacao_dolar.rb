# Cotação oficial do dólar (PTAX) da API pública do Banco Central (Olinda).
# Usada para converter o preço de exportação (US$/kg) para reais.
module CotacaoDolar
  BASE = "https://olinda.bcb.gov.br/olinda/servico/PTAX/versao/v1/odata/".freeze

  module_function

  def atual
    ApiExterna.com_cache("ptax_dolar", validade_horas: 6) do
      fim = Date.current
      inicio = fim - 10 # pega alguns dias para cobrir fim de semana e feriado
      url = "#{BASE}CotacaoDolarPeriodo(dataInicial=@dataInicial,dataFinalCotacao=@dataFinalCotacao)" \
            "?@dataInicial='#{inicio.strftime('%m-%d-%Y')}'&@dataFinalCotacao='#{fim.strftime('%m-%d-%Y')}'" \
            "&$format=json"
      valores = ApiExterna.get_json(url)["value"] || []
      ultima = valores.last
      raise ApiExterna::Erro, "PTAX sem cotação no período" unless ultima

      {
        compra: ultima["cotacaoCompra"].to_f,
        venda: ultima["cotacaoVenda"].to_f,
        data_hora: ultima["dataHoraCotacao"],
        historico: valores.map { |v| { data: v["dataHoraCotacao"].to_s[0, 10], venda: v["cotacaoVenda"].to_f } }
      }
    end
  end
end
