class LeituraSensor < ApplicationRecord
  self.table_name = "leitura_sensores"

  belongs_to :sensor

  # Faixas físicas do DHT22 (−40 a 80 °C, 0 a 100 %). Fora delas é erro de leitura do sensor, não clima.
  validates :data_hora, presence: true
  validates :temperatura, presence: { message: "precisa ser um número" },
                          numericality: { greater_than_or_equal_to: -40, less_than_or_equal_to: 80, message: "fora da faixa do sensor (−40 a 80 °C)" }
  validates :umidade, presence: { message: "precisa ser um número" },
                      numericality: { greater_than_or_equal_to: 0, less_than_or_equal_to: 100, message: "fora da faixa do sensor (0 a 100 %)" }
  validate :data_hora_nao_no_futuro

  # Converte o valor que veio do dispositivo ("25,4", "25.4", 25.4) em número; texto inválido vira nil
  def self.numero(valor)
    return nil if valor.blank?

    Float(valor.to_s.strip.tr(",", "."))
  rescue ArgumentError, TypeError
    nil
  end

  after_create :processar_regras_e_ia

  def as_json_public
    {
      id: id,
      sensor_id: sensor_id,
      sensor_codigo: sensor&.codigo,
      lote_id: sensor&.lote_id,
      lote_nome: sensor&.lote&.nome,
      propriedade: sensor&.lote&.propriedade&.nome,
      cultura: (cult = sensor&.lote&.cultura_ativa)&.nome,
      # faixa ideal da cultura do lote: as telas marcam "fora da faixa" com ela (antes usavam 30 °C fixo)
      faixa: cult && { temperatura_min: cult.temperatura_min.to_f, temperatura_max: cult.temperatura_max.to_f,
                       umidade_min: cult.umidade_min.to_f, umidade_max: cult.umidade_max.to_f },
      temperatura: temperatura.to_f,
      umidade: umidade.to_f,
      data_hora: data_hora&.iso8601
    }
  end

  private

  def processar_regras_e_ia
    lote = sensor&.lote
    return unless lote

    cultura = lote.cultura_ativa
    if cultura
      # 1. Regras de Negócio para Desvios e Alertas
      gerar_alertas_desvio(cultura, lote)
      # 2. Regras da Janela de Colheita
      atualizar_inteligencia_colheita(cultura, lote)
    end
  end

  def data_hora_nao_no_futuro
    errors.add(:data_hora, "está no futuro (confira o relógio do dispositivo)") if data_hora && data_hora > 10.minutes.from_now
  end

  def gerar_alertas_desvio(cultura, lote)
    t = temperatura.to_f
    u = umidade.to_f

    if t > cultura.temperatura_max.to_f
      registrar_alerta("TEMPERATURA_ALTA", "Temperatura de #{t}°C acima do limite máximo (#{cultura.temperatura_max}°C) para #{cultura.nome} no lote #{lote.nome}.")
    elsif t < cultura.temperatura_min.to_f
      registrar_alerta("TEMPERATURA_BAIXA", "Temperatura de #{t}°C abaixo do limite mínimo (#{cultura.temperatura_min}°C) para #{cultura.nome} no lote #{lote.nome}.")
    end

    if u > cultura.umidade_max.to_f
      registrar_alerta("UMIDADE_ALTA", "Umidade de #{u}% acima do limite seguro (#{cultura.umidade_max}%). Risco elevado de doenças fúngicas no lote #{lote.nome}.")
    elsif u < cultura.umidade_min.to_f
      registrar_alerta("ESTRESSE_HIDRICO", "Umidade de #{u}% abaixo do recomendado (#{cultura.umidade_min}%). Estresse hídrico detectado no lote #{lote.nome}.")
    end
  end

  # Um alerta aberto por tipo e por sensor: enquanto ele não é resolvido, novas leituras fora da faixa só
  # atualizam o valor e a hora (antes cada leitura criava um alerta — ~240 por hora com o ESP32 a cada 15 s).
  def registrar_alerta(tipo, mensagem)
    quando = data_hora || Time.current
    aberto = sensor.alertas.where(tipo: tipo, resolvido: false).order(data_hora: :desc).first
    if aberto
      aberto.update!(mensagem: mensagem, data_hora: [aberto.data_hora, quando].compact.max)
    else
      sensor.alertas.create!(tipo: tipo, mensagem: mensagem, data_hora: quando, resolvido: false)
    end
  end

  def atualizar_inteligencia_colheita(cultura, lote)
    historico = lote.historico_ativo
    return unless historico&.data_plantio

    dias_decorridos = (Date.current - historico.data_plantio).to_i
    ciclo_dias = cultura.ciclo_medio_dias

    # Se estiver acima de 60% do ciclo, gera/atualiza a recomendação de colheita
    # (sem reabrir uma janela que o produtor já aceitou ou acabou de rejeitar)
    if dias_decorridos >= (ciclo_dias * 0.6) && RecomendacaoColheita.pode_sugerir?(lote)
      dias_restantes = [ciclo_dias - dias_decorridos, 2].max
      inicio = Date.current + [dias_restantes - 4, 1].max.days
      fim = inicio + 7.days

      # Confiança baseada na estabilidade térmica e umidade atual
      temp_ok = temperatura.between?(cultura.temperatura_min, cultura.temperatura_max)
      umid_ok = umidade.between?(cultura.umidade_min, cultura.umidade_max)
      confianca = 85.0
      confianca += 5.0 if temp_ok
      confianca += 4.5 if umid_ok
      confianca = [confianca, 99.0].min

      rec = lote.recomendacao_colheitas.find_or_initialize_by(status: "PENDENTE")
      rec.data_inicio = inicio
      rec.data_fim = fim
      rec.grau_confianca = confianca.round(2)
      rec.data_atualizacao = Time.current
      rec.save!
    end
  end
end
