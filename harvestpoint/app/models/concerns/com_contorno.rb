# Contorno desenhado no mapa (propriedade ou lote): lista de pontos [latitude, longitude].
# Valida o formato e calcula a área em hectares (projeção local, boa para áreas de fazenda).
module ComContorno
  extend ActiveSupport::Concern

  MAX_PONTOS = 500
  RAIO_TERRA_M = 6_371_008.8

  included do
    validate :contorno_valido
  end

  # Converte o que veio da API em [[lat, lon], ...] ou nil (apagar o desenho).
  def self.normalizar(valor)
    return nil if valor.blank?
    return :invalido unless valor.is_a?(Array) && valor.size <= MAX_PONTOS

    valor.map do |p|
      raise TypeError unless p.is_a?(Array) && p.size == 2

      [Float(p[0]), Float(p[1])]
    end
  rescue ArgumentError, TypeError
    :invalido
  end

  # Área do polígono em hectares (fórmula do laço sobre projeção equiretangular no centro do desenho).
  def self.area_ha(pontos)
    return 0.0 if pontos.blank? || pontos.size < 3

    lat0 = pontos.sum { |p| p[0] } / pontos.size * Math::PI / 180
    xy = pontos.map { |lat, lon| [lon * Math::PI / 180 * Math.cos(lat0) * RAIO_TERRA_M, lat * Math::PI / 180 * RAIO_TERRA_M] }
    soma = xy.each_with_index.sum { |(x1, y1), i| x2, y2 = xy[(i + 1) % xy.size]; x1 * y2 - x2 * y1 }
    (soma.abs / 2.0 / 10_000).round(2)
  end

  # ponto [lat, lon] dentro do polígono (raio cruzando as bordas)
  def self.ponto_dentro?(ponto, poligono)
    lat, lon = ponto
    dentro = false
    poligono.each_with_index do |(yi, xi), i|
      yj, xj = poligono[i - 1]
      dentro = !dentro if (yi > lat) != (yj > lat) && lon < (xj - xi) * (lat - yi) / (yj - yi) + xi
    end
    dentro
  end

  def area_contorno_ha
    contorno.present? ? ComContorno.area_ha(contorno) : nil
  end

  private

  def contorno_valido
    return if contorno.nil?

    unless contorno.is_a?(Array) && contorno.size.between?(3, MAX_PONTOS) &&
           contorno.all? { |p| p.is_a?(Array) && p.size == 2 && p.all? { |v| v.is_a?(Numeric) && v.finite? } }
      errors.add(:contorno, "precisa ter de 3 a #{MAX_PONTOS} pontos com latitude e longitude")
      return
    end
    unless contorno.all? { |lat, lon| lat.between?(-90, 90) && lon.between?(-180, 180) }
      errors.add(:contorno, "tem pontos fora do mapa")
      return
    end
    errors.add(:contorno, "tem área muito pequena") if ComContorno.area_ha(contorno) < 0.01
  end
end
