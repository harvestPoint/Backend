class Sensor < ApplicationRecord
  self.table_name = "sensores"

  belongs_to :lote
  has_many :leitura_sensores, dependent: :destroy
  has_many :alertas, dependent: :destroy

  STATUSES = %w[ATIVO INATIVO MANUTENCAO].freeze

  validates :codigo, presence: true, length: { maximum: 50 }, uniqueness: { case_sensitive: false }
  validates :status, presence: true, inclusion: { in: STATUSES }
  validates :latitude, numericality: { greater_than_or_equal_to: -90, less_than_or_equal_to: 90 }, allow_nil: true
  validates :longitude, numericality: { greater_than_or_equal_to: -180, less_than_or_equal_to: 180 }, allow_nil: true
  validate :posicao_completa

  # true quando o ponto marcado fica dentro da área desenhada do lote (nil se não dá para saber)
  def dentro_do_lote?
    return nil if latitude.nil? || lote&.contorno.blank?

    ComContorno.ponto_dentro?([latitude.to_f, longitude.to_f], lote.contorno)
  end

  def ultima_leitura
    leitura_sensores.order(data_hora: :desc).first
  end

  def as_json_public
    ult = ultima_leitura
    {
      id: id,
      codigo: codigo,
      lote_id: lote_id,
      lote_nome: lote&.nome,
      propriedade: lote&.propriedade&.nome,
      status: status,
      latitude: latitude&.to_f,
      longitude: longitude&.to_f,
      ultima_temperatura: ult&.temperatura&.to_f,
      ultima_umidade: ult&.umidade&.to_f,
      ultima_leitura_em: ult&.data_hora&.iso8601,
      total_leituras: leitura_sensores.count,
      alertas_pendentes_count: alertas.where(resolvido: false).count
    }
  end

  private

  def posicao_completa
    errors.add(:posicao, "precisa de latitude e longitude juntas") if latitude.nil? != longitude.nil?
  end
end
