module Api
  module Auth
    class SessionsController < ApplicationController
      before_action :authenticate_user!, only: %i[show destroy]

      # Contra tentativa de senha em massa. É por e-mail, e não por IP: atrás
      # do proxy da Vercel todo mundo chega com o mesmo IP.
      rate_limit to: 10, within: 3.minutes, only: :create,
        by: -> { (params.dig(:user, :email) || params[:email]).to_s.strip.downcase },
        store: LIMITE_TENTATIVAS_STORE, with: -> { render_muitas_tentativas }

      def create
        source = params[:user].present? ? params[:user] : params
        email = source[:email].to_s.strip.downcase
        password = source[:senha].presence || source[:password]

        if email.blank? || password.blank?
          return render json: {
            error: "invalid_credentials",
            message: "Email e senha são obrigatórios"
          }, status: :unauthorized
        end

        user = Usuario.find_by(email: email)

        # Mesma resposta para e-mail inexistente e senha errada, para o login
        # não revelar quais e-mails têm conta.
        unless user&.authenticate(password.to_s)
          return render json: {
            error: "invalid_credentials",
            message: "Credenciais inválidas"
          }, status: :unauthorized
        end

        token = user.issue_api_token!
        render json: {
          data: {
            user: user.as_json_public,
            token: token
          }
        }, status: :ok
      end

      def show
        render json: { data: { user: current_user.as_json_public } }, status: :ok
      end

      def destroy
        current_user.clear_api_token!
        render json: { data: {}, message: "Logout realizado" }, status: :ok
      end
    end
  end
end
