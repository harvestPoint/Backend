class Alerta < ApplicationRecord
  self.table_name = "alertas"

  # Como o alerta foi resolvido (popup da tela de Alertas)
  ACOES_RESOLUCAO = %w[IRRIGACAO MANEJO SENSOR NORMALIZOU FALSO_ALARME OUTRO].freeze

  belongs_to :sensor
  belongs_to :resolvido_por, class_name: "Usuario", optional: true

  validates :tipo, presence: true, length: { maximum: 50 }
  validates :mensagem, presence: true
  validates :data_hora, presence: true
  validates :resolvido, inclusion: { in: [true, false] }
  validates :resolucao_acao, inclusion: { in: ACOES_RESOLUCAO }, allow_nil: true
  validates :resolucao_descricao, length: { maximum: 500 }
  validate :descricao_quando_outro

  # Sem argumentos continua funcionando como antes (só marca resolvido).
  def resolver!(acao: nil, descricao: nil, usuario: nil)
    update!(
      resolvido: true,
      resolvido_em: Time.current,
      resolucao_acao: acao.presence,
      resolucao_descricao: descricao.to_s.strip.presence,
      resolvido_por: usuario
    )
  end

  # Desfaz a resolução (botão "Desfazer"/"Reabrir" na tela de Alertas)
  def reabrir!
    update!(resolvido: false, resolvido_em: nil, resolucao_acao: nil, resolucao_descricao: nil, resolvido_por: nil)
  end

  def as_json_public
    {
      id: id,
      sensor_id: sensor_id,
      sensor_codigo: sensor&.codigo,
      lote_id: sensor&.lote_id,
      lote_nome: sensor&.lote&.nome,
      propriedade: sensor&.lote&.propriedade&.nome,
      cultura: sensor&.lote&.cultura_ativa&.nome,
      tipo: tipo,
      severidade: tipo.include?("ALTA") || tipo.include?("ESTRESSE") ? "crítico" : "aviso",
      mensagem: mensagem,
      data_hora: data_hora&.iso8601,
      resolvido: resolvido,
      resolvido_em: resolvido_em&.iso8601,
      resolucao_acao: resolucao_acao,
      resolucao_descricao: resolucao_descricao,
      resolvido_por: resolvido_por&.nome
    }
  end

  private

  def descricao_quando_outro
    return unless resolucao_acao == "OUTRO" && resolucao_descricao.to_s.strip.length < 5

    errors.add(:resolucao_descricao, "precisa descrever o que foi feito (mínimo 5 letras)")
  end
end
