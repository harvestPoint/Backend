# Monta o payload estruturado para o Backend-IA respeitando estritamente o RBAC
# do usuário autenticado (PRODUTOR vê apenas suas propriedades/lotes; TECNICO vê tudo)
# e utilizando apenas dados reais persistidos no PostgreSQL e APIs públicas integradas.
class AnalisePayloadBuilder
  MAX_LEITURAS = 5000

  def initialize(usuario:, filtros: {})
    @usuario = usuario
    @filtros = filtros.symbolize_keys
  end

  def construir
    propriedades = @usuario.propriedades_visiveis.order(:nome).to_a
    lotes_visiveis = @usuario.lotes_visiveis
                             .includes(:propriedade, :sensores, :recomendacao_colheitas, historico_cultivos: :cultura)
                             .order(:nome)
                             .to_a

    # Aplica escopo dos filtros informados (sem expor recursos fora do RBAC)
    prop_id = inteiro_positivo(@filtros[:propriedade_id])
    cult_id = inteiro_positivo(@filtros[:cultura_id])
    lote_id = inteiro_positivo(@filtros[:lote_id])

    lotes_filtrados = lotes_visiveis.select do |l|
      ok = true
      ok &&= (l.propriedade_id == prop_id) if prop_id
      ok &&= (l.id == lote_id) if lote_id
      ok &&= (l.cultura_ativa&.id == cult_id) if cult_id
      ok
    end

    lotes_ids = lotes_filtrados.map(&:id)
    sensores = Sensor.where(lote_id: lotes_ids).order(:id).to_a
    sensor_ids = sensores.map(&:id)

    leituras_scope = LeituraSensor.where(sensor_id: sensor_ids).order(data_hora: :desc)
    dias = inteiro_positivo(@filtros[:dias])
    if @filtros[:data_inicio].present?
      begin
        dt_ini = Time.zone.parse(@filtros[:data_inicio].to_s)&.beginning_of_day
        leituras_scope = leituras_scope.where("data_hora >= ?", dt_ini) if dt_ini
      rescue ArgumentError
        nil
      end
    elsif dias
      leituras_scope = leituras_scope.where("data_hora >= ?", dias.days.ago.beginning_of_day)
    end

    if @filtros[:data_fim].present?
      begin
        dt_fim = Time.zone.parse(@filtros[:data_fim].to_s)&.end_of_day
        leituras_scope = leituras_scope.where("data_hora <= ?", dt_fim) if dt_fim
      rescue ArgumentError
        nil
      end
    end

    leituras = leituras_scope.limit(MAX_LEITURAS).to_a.reverse

    prop_ids = propriedades.map(&:id)
    climas = ClimaRegiao.where(propriedade_id: prop_ids).order(:data_previsao).to_a
    culturas = Cultura.order(:nome).to_a
    precos = PrecoMercado.includes(:cultura).order(data_cotacao: :desc).limit(100).to_a

    {
      propriedades: propriedades.map { |p| serializar_propriedade(p) },
      culturas: culturas.map { |c| serializar_cultura(c) },
      lotes: lotes_visiveis.map { |l| serializar_lote(l) },
      sensores: sensores.map { |s| serializar_sensor(s) },
      leituras: leituras.map { |r| serializar_leitura(r) },
      clima_regioes: climas.map { |c| serializar_clima(c) },
      precos_mercado: precos.map { |pm| serializar_preco(pm) },
      exportacao_comex: buscar_exportacao_comex,
      logistica_comex: buscar_logistica_comex,
      dolar: buscar_dolar,
      custos_logisticos: [],
      filtros: {
        propriedade_id: prop_id,
        cultura_id: cult_id,
        lote_id: lote_id,
        data_inicio: @filtros[:data_inicio].presence,
        data_fim: @filtros[:data_fim].presence,
        dias: dias
      },
      data_referencia: Time.current.iso8601,
      origem_dados: "banco_rails"
    }
  end

  private

  def inteiro_positivo(val)
    return nil if val.blank?

    n = Integer(val, 10)
    n.positive? ? n : nil
  rescue ArgumentError, TypeError
    nil
  end

  def serializar_propriedade(p)
    {
      id: p.id,
      nome: p.nome,
      municipio: p.municipio,
      latitude: p.latitude.to_f,
      longitude: p.longitude.to_f,
      area_total: p.area_total.to_f
    }
  end

  def serializar_cultura(c)
    {
      id: c.id,
      nome: c.nome,
      ciclo_medio_dias: c.ciclo_medio_dias,
      temperatura_min: c.temperatura_min.to_f,
      temperatura_max: c.temperatura_max.to_f,
      umidade_min: c.umidade_min.to_f,
      umidade_max: c.umidade_max.to_f
    }
  end

  def serializar_lote(l)
    hist = l.historico_ativo
    cult = hist&.cultura
    rec = l.recomendacao_colheitas.reject { |r| r.status == "REJEITADA" }.max_by(&:data_atualizacao)
    {
      id: l.id,
      nome: l.nome,
      propriedade_id: l.propriedade_id,
      propriedade: l.propriedade&.nome,
      cultura_id: cult&.id,
      cultura: cult&.nome,
      area: l.area.to_f,
      area_ha: l.area.to_f,
      data_plantio: hist&.data_plantio&.to_s,
      data_fim_ciclo: hist&.data_fim_ciclo&.to_s,
      previsao_colheita_cadastrada: hist&.data_fim_ciclo&.to_s,
      data_inicio_recomendacao: rec&.data_inicio&.to_s,
      data_fim_recomendacao: rec&.data_fim&.to_s,
      status: hist&.status || "ATIVO"
    }
  end

  def serializar_sensor(s)
    {
      id: s.id,
      codigo: s.codigo,
      lote_id: s.lote_id,
      status: s.status
    }
  end

  def serializar_leitura(r)
    {
      id: r.id,
      sensor_id: r.sensor_id,
      temperatura: r.temperatura.to_f,
      umidade: r.umidade.to_f,
      data_hora: r.data_hora&.iso8601
    }
  end

  def serializar_clima(c)
    {
      id: c.id,
      propriedade_id: c.propriedade_id,
      data_previsao: c.data_previsao&.to_s,
      temperatura_min: c.temperatura_min.to_f,
      temperatura_max: c.temperatura_max.to_f,
      chance_chuva_percentual: c.chance_chuva_percentual.to_f,
      precipitacao_mm: c.precipitacao_mm&.to_f
    }
  end

  def serializar_preco(pm)
    {
      id: pm.id,
      cultura_id: pm.cultura_id,
      cultura_nome: pm.cultura&.nome,
      preco_medio: pm.preco_medio.to_f,
      moeda: pm.moeda,
      data_cotacao: pm.data_cotacao&.to_s
    }
  end

  def buscar_exportacao_comex
    return [] if Rails.env.test?

    ComexStat::PRODUTOS.keys.map do |chave|
      res = ComexStat.exportacao(chave)
      res[:dados].merge("fonte" => res[:fonte], "atualizado_em" => res[:atualizado_em])
    rescue ApiExterna::Erro => e
      { "produto" => ComexStat::PRODUTOS[chave][:nome], "erro" => e.message }
    end
  end

  def buscar_logistica_comex
    return [] if Rails.env.test?

    ComexStat::PRODUTOS.keys.map do |chave|
      res = ComexStat.logistica(chave)
      res[:dados].merge("fonte" => res[:fonte], "atualizado_em" => res[:atualizado_em])
    rescue ApiExterna::Erro => e
      { "produto" => ComexStat::PRODUTOS[chave][:nome], "erro" => e.message }
    end
  end

  def buscar_dolar
    return nil if Rails.env.test?

    res = CotacaoDolar.atual
    res[:dados].merge("fonte" => res[:fonte], "atualizado_em" => res[:atualizado_em])
  rescue ApiExterna::Erro => e
    { "erro" => e.message }
  end
end
