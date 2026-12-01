# Data de criação do token de login, para ele expirar (antes valia para sempre).
# Só adiciona uma coluna; nada é apagado. Rollback: remove a coluna.
class AddApiTokenGeradoEmToUsuarios < ActiveRecord::Migration[8.1]
  def change
    add_column :usuarios, :api_token_gerado_em, :datetime
  end
end
