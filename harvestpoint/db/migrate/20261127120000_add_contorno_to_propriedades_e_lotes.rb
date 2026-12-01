# Contorno desenhado no mapa: lista de pontos [latitude, longitude] (polígono fechado).
# Colunas novas e opcionais: nada do que já existe muda.
class AddContornoToPropriedadesELotes < ActiveRecord::Migration[8.1]
  def change
    add_column :propriedades, :contorno, :jsonb
    add_column :lotes, :contorno, :jsonb
  end
end
