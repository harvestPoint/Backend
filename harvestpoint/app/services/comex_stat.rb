# Cliente da API pública do Comex Stat (Ministério do Desenvolvimento, Indústria e Comércio).
# Documentação: https://api-comexstat.mdic.gov.br/docs
# Usamos as exportações brasileiras de manga e uva frescas (dados oficiais, mensais).
module ComexStat
  URL = "https://api-comexstat.mdic.gov.br/general?language=pt".freeze

  # NCM = código do produto na nomenclatura do Mercosul
  PRODUTOS = {
    "manga" => { nome: "Manga", ncm: "08045020" },
    "uva" => { nome: "Uva", ncm: "08061000" }
  }.freeze

  MESES = %w[Jan Fev Mar Abr Mai Jun Jul Ago Set Out Nov Dez].freeze

  module_function

  # A API só devolve linhas quando o período fica dentro de UM ano civil
  # (ex.: 2025-01 a 2025-12). Um período como 2024-10 a 2026-09 volta vazio.
  # Por isso o período é dividido em pedaços de um ano cada.

  # Último mês fechado (a API publica com cerca de um mês de atraso)
  def ultimo_mes
    Date.current.prev_month
  end

  # Exportação: o ano anterior inteiro + o ano atual até o último mês fechado (2 chamadas)
  def periodo_exportacao
    fim = ultimo_mes
    { inicio: Date.new(fim.year - 1, 1, 1), fim: fim }
  end

  # Logística: os últimos 12 meses fechados (1 ou 2 chamadas)
  def periodo_logistica
    fim = ultimo_mes
    { inicio: (fim << 11).beginning_of_month, fim: fim }
  end

  def texto_periodo(p)
    { "from" => p[:inicio].strftime("%Y-%m"), "to" => p[:fim].strftime("%Y-%m") }
  end

  # Divide o período em pedaços, um por ano civil
  def pedacos_por_ano(p)
    (p[:inicio].year..p[:fim].year).map do |ano|
      de = [p[:inicio], Date.new(ano, 1, 1)].max
      ate = [p[:fim], Date.new(ano, 12, 1)].min
      { "from" => de.strftime("%Y-%m"), "to" => ate.strftime("%Y-%m") }
    end
  end

  def consultar(ncm, detalhes, por_mes:, periodo:)
    lista = pedacos_por_ano(periodo).flat_map do |pedaco|
      corpo = {
        "flow" => "export",
        "monthDetail" => por_mes,
        "period" => pedaco,
        "filters" => [{ "filter" => "ncm", "values" => [ncm] }],
        "details" => detalhes,
        "metrics" => %w[metricFOB metricKG]
      }
      resposta = ApiExterna.post_json(URL, corpo)
      linhas = resposta.dig("data", "list") || []
      linhas.is_a?(Array) ? linhas : []
    end
    if lista.empty?
      p = texto_periodo(periodo)
      Rails.logger.warn("[ComexStat] nenhuma linha para NCM #{ncm} entre #{p['from']} e #{p['to']}")
      raise ApiExterna::Erro, "o Comex Stat não devolveu linhas para o NCM #{ncm} no período #{p['from']} a #{p['to']}"
    end
    lista
  end

  # Lê um campo da linha aceitando nomes alternativos (a API pode chamar o campo de outro jeito)
  def campo(linha, *nomes)
    nomes.each { |n| return linha[n] if linha[n].present? }
    nil
  end

  # ---- Exportação por destino e por mês ----
  def exportacao(chave)
    produto = PRODUTOS.fetch(chave)
    # Dado mensal: a cópia salva vale 48 horas
    ApiExterna.com_cache("comex_exportacao_#{chave}", validade_horas: 48, valido: ->(d) { d["meses"].present? }) do
      linhas = consultar(produto[:ncm], ["country"], por_mes: true, periodo: periodo_exportacao)
      resumir_exportacao(produto, linhas)
    end
  end

  def resumir_exportacao(produto, linhas)
    por_mes = Hash.new { |h, k| h[k] = { kg: 0.0, fob: 0.0 } }
    linhas.each do |l|
      chave = format("%04d-%02d", l["year"].to_i, l["monthNumber"].to_i)
      por_mes[chave][:kg] += l["metricKG"].to_f
      por_mes[chave][:fob] += l["metricFOB"].to_f
    end
    meses = por_mes.sort.map { |k, v| { mes: k, kg: v[:kg].round, fob_usd: v[:fob].round } }

    # Média de cada mês do ano (jan..dez) nos anos disponíveis
    media_mes = (1..12).map do |m|
      do_mes = meses.select { |x| x[:mes].end_with?(format("-%02d", m)) }
      kg = do_mes.empty? ? 0 : do_mes.sum { |x| x[:kg] } / do_mes.size
      { mes: m, nome: MESES[m - 1], kg_medio: kg.round }
    end
    pico = media_mes.max_by(4) { |x| x[:kg_medio] }.map { |x| x[:mes] }.sort

    ultimos12 = meses.last(12).map { |x| x[:mes] }
    recentes = linhas.select { |l| ultimos12.include?(format("%04d-%02d", l["year"].to_i, l["monthNumber"].to_i)) }
    total_kg = recentes.sum { |l| l["metricKG"].to_f }
    total_fob = recentes.sum { |l| l["metricFOB"].to_f }

    destinos = recentes.group_by { |l| campo(l, "country", "pais", "countryName") || "Não informado" }.map do |pais, ls|
      kg = ls.sum { |l| l["metricKG"].to_f }
      { pais: pais, kg: kg.round, fob_usd: ls.sum { |l| l["metricFOB"].to_f }.round,
        participacao: total_kg.positive? ? (kg / total_kg * 100).round(1) : 0 }
    end.sort_by { |d| -d[:kg] }.first(6)

    {
      produto: produto[:nome],
      ncm: produto[:ncm],
      meses: meses,
      media_por_mes: media_mes,
      meses_pico: pico,
      top_destinos: destinos,
      total_kg_12m: total_kg.round,
      total_fob_usd_12m: total_fob.round,
      preco_medio_usd_kg: total_kg.positive? ? (total_fob / total_kg).round(2) : nil
    }
  end

  # ---- Logística: modal de transporte (via) e porto/aeroporto de saída (URF) ----
  def logistica(chave)
    produto = PRODUTOS.fetch(chave)
    ApiExterna.com_cache("comex_logistica_#{chave}", validade_horas: 48, valido: ->(d) { d["total_kg"].to_f.positive? }) do
      linhas = consultar(produto[:ncm], %w[via urf], por_mes: false, periodo: periodo_logistica)
      total = linhas.sum { |l| l["metricKG"].to_f }
      agrupar = lambda do |nomes|
        linhas.group_by { |l| campo(l, *nomes) || "Não informado" }.map do |nome, ls|
          kg = ls.sum { |l| l["metricKG"].to_f }
          { nome: nome, kg: kg.round, fob_usd: ls.sum { |l| l["metricFOB"].to_f }.round,
            participacao: total.positive? ? (kg / total * 100).round(1) : 0 }
        end.sort_by { |x| -x[:kg] }
      end
      {
        produto: produto[:nome],
        ncm: produto[:ncm],
        periodo: texto_periodo(periodo_logistica),
        total_kg: total.round,
        modais: agrupar.call(%w[via transportMode modal]).first(5),
        saidas: agrupar.call(%w[urf customsUnit unidadeRF]).first(6)
      }
    end
  end
end
