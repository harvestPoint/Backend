# Guarda COMO o alerta foi resolvido (popup "Resolver alerta" da tela de Alertas):
# a ação tomada, uma descrição livre, quando e por quem. Colunas opcionais: alertas antigos ficam com nulo.
class AddResolucaoToAlertas < ActiveRecord::Migration[8.1]
  def change
    add_column :alertas, :resolvido_em, :datetime
    add_column :alertas, :resolucao_acao, :string, limit: 40
    add_column :alertas, :resolucao_descricao, :text
    add_reference :alertas, :resolvido_por, foreign_key: { to_table: :usuarios }, null: true
  end
end
