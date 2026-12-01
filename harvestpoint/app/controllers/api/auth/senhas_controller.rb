module Api
  module Auth
    # Esqueci minha senha:
    #   POST /api/auth/senha/esqueci   { email }          -> sempre 200 (não revela se o e-mail tem conta)
    #   POST /api/auth/senha/redefinir { token, senha }   -> troca a senha; o link vale 30 min e só uma vez
    class SenhasController < ApplicationController
      VALIDADE = 30.minutes

      rate_limit to: 5, within: 15.minutes, only: :esqueci,
        by: -> { params[:email].to_s.strip.downcase },
        store: LIMITE_TENTATIVAS_STORE, with: -> { render_muitas_tentativas }
      rate_limit to: 10, within: 15.minutes, only: :redefinir,
        by: -> { request.remote_ip },
        store: LIMITE_TENTATIVAS_STORE, with: -> { render_muitas_tentativas }

      def esqueci
        email = params[:email].to_s.strip.downcase
        resposta = { message: "Se este e-mail tiver conta, enviamos um link para criar uma nova senha. Ele vale por 30 minutos." }
        usuario = email.present? ? Usuario.find_by(email: email) : nil

        if usuario
          token = SecureRandom.urlsafe_base64(32)
          usuario.update_columns(reset_senha_digest: Usuario.digest_token(token), reset_senha_enviado_em: Time.current)
          link = "#{frontend_url}/redefinir-senha?token=#{token}"
          begin
            SenhaMailer.redefinir(usuario, link).deliver_now
          rescue StandardError => e
            Rails.logger.warn("[senha] e-mail não enviado: #{e.class}")
          end
          Rails.logger.info("[senha] link de redefinição gerado para usuário ##{usuario.id}")
          # sem servidor de e-mail em desenvolvimento: devolve o link para dar para testar
          resposta[:link_dev] = link if Rails.env.development?
        end

        render json: resposta
      end

      def redefinir
        token = params[:token].to_s
        senha = params[:senha].to_s
        usuario = token.present? ? Usuario.find_by(reset_senha_digest: Usuario.digest_token(token)) : nil

        if usuario.nil? || usuario.reset_senha_enviado_em.nil? || usuario.reset_senha_enviado_em < VALIDADE.ago
          return render json: { error: "token_invalido", message: "Este link expirou ou já foi usado. Peça um novo." }, status: :unprocessable_entity
        end

        usuario.password = senha
        if usuario.save
          # link de uso único e encerra as sessões abertas com a senha antiga
          usuario.update_columns(reset_senha_digest: nil, reset_senha_enviado_em: nil, api_token_digest: nil, api_token_gerado_em: nil)
          render json: { message: "Senha alterada. Entre com a nova senha." }
        else
          render json: { error: "validation_failed", message: usuario.errors.full_messages.to_sentence, details: usuario.errors.full_messages },
                 status: :unprocessable_entity
        end
      end

      private

      def frontend_url
        ENV.fetch("FRONTEND_URL", ENV.fetch("FRONTEND_ORIGINS", "http://localhost:5173").split(",").first.to_s.strip).chomp("/")
      end
    end
  end
end
