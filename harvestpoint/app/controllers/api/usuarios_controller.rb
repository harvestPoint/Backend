module Api
  class UsuariosController < ApplicationController
    before_action :authenticate_user!
    before_action :set_usuario, only: %i[show update]
    before_action :somente_proprio_ou_tecnico!, only: %i[show update]

    def index
      # Produtor só enxerga a própria conta; a lista completa (com CPF/CNPJ,
      # e-mail e telefone) é da tela Cadastros › Produtores, que é do técnico.
      usuarios = current_user.tecnico? ? Usuario.order(:nome) : Usuario.where(id: current_user.id)
      if params[:tipo].present?
        usuarios = usuarios.where(tipo_usuario: params[:tipo].to_s.upcase)
      end

      render json: {
        total: usuarios.count,
        data: usuarios.map(&:as_json_public)
      }, status: :ok
    end

    def show
      render json: { data: @usuario.as_json_public }, status: :ok
    end

    def update
      permitted = params.permit(:nome, :email, :telefone, :cpf_cnpj, :tipo_usuario, :senha, :password)
      nova_senha = permitted[:senha].presence || permitted[:password].presence

      # Trocar o tipo da conta (PRODUTOR/TECNICO) é coisa de técnico; e a senha
      # só o próprio dono muda. Sem isso, qualquer conta virava técnico sozinha.
      if permitted[:tipo_usuario].present? && !current_user.tecnico?
        return render_proibido("Só um técnico pode alterar o tipo da conta")
      end
      if nova_senha && @usuario != current_user
        return render_proibido("Só o dono da conta pode trocar a senha")
      end
      # Com uma sessão roubada, dava para trocar a senha e tomar a conta. Agora precisa da senha atual
      # (a tela Minha conta usa o link de redefinição por e-mail, que continua igual).
      if nova_senha && !current_user.authenticate(params[:senha_atual].to_s)
        return render json: { error: "invalid_data", message: "Senha atual incorreta", fields: { senha_atual: ["Informe a senha atual"] } }, status: :unprocessable_content
      end

      @usuario.nome = permitted[:nome] if permitted[:nome].present?
      @usuario.email = permitted[:email] if permitted[:email].present?
      @usuario.telefone = permitted[:telefone] if permitted[:telefone].present?
      @usuario.cpf_cnpj = permitted[:cpf_cnpj] if permitted[:cpf_cnpj].present?
      @usuario.tipo_usuario = permitted[:tipo_usuario].to_s.upcase if permitted[:tipo_usuario].present?
      @usuario.password = nova_senha if nova_senha

      if @usuario.save
        render json: { data: @usuario.as_json_public, message: "Perfil atualizado com sucesso" }, status: :ok
      else
        render_validation_errors(@usuario)
      end
    end

    private

    def set_usuario
      @usuario = params[:id] == "me" ? current_user : Usuario.find(params[:id])
    end

    # Produtor só lê e altera a própria conta; técnico gerencia as demais.
    def somente_proprio_ou_tecnico!
      return if @usuario == current_user || current_user.tecnico?

      render_proibido("Você não tem permissão para acessar esta conta")
    end
  end
end
