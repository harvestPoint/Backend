# Ponto exato do kit no mapa (marcado pelo técnico). Colunas novas e opcionais.
class AddPosicaoToSensores < ActiveRecord::Migration[8.1]
  def change
    add_column :sensores, :latitude, :decimal, precision: 10, scale: 7
    add_column :sensores, :longitude, :decimal, precision: 10, scale: 7
  end
end
