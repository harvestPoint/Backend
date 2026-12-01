# "Esqueci minha senha": guarda só o resumo (SHA-256) do token de redefinição e quando foi pedido.
class AddResetSenhaToUsuarios < ActiveRecord::Migration[8.1]
  def change
    add_column :usuarios, :reset_senha_digest, :string, limit: 64
    add_column :usuarios, :reset_senha_enviado_em, :datetime
    add_index :usuarios, :reset_senha_digest, unique: true
  end
end
