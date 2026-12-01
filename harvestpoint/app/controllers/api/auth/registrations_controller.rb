module Api
  module Auth
    class RegistrationsController < ApplicationController
      # POST /api/auth/signup
      # - Técnico: não cadastra fazenda (ele acompanha as fazendas dos produtores).
      # - Produtor: pode mandar a fazenda agora (nome, município, área e coordenadas)
      #   ou deixar em branco e cadastrar depois pela tela de Perfil.
      def create
        user = Usuario.new(registration_params)

        if user.tecnico? && !convite_valido?
          return render json: {
            error: "invalid_invite",
            message: "Código de convite inválido",
            fields: { convite: [ "Código de convite inválido. Peça o código à coordenação do projeto." ] }
          }, status: :forbidden
        end

        ActiveRecord::Base.transaction do
          user.save!
          dados_fazenda = fazenda_params(user)
          user.propriedades.create!(dados_fazenda) if dados_fazenda
        end

        token = user.issue_api_token!
        render json: {
          data: {
            user: user.as_json_public,
            token: token
          },
          message: "Cadastro realizado"
        }, status: :created
      rescue ActiveRecord::RecordInvalid => e
        registro = e.record
        if registro.is_a?(Usuario) && email_taken?(registro)
          render json: {
            error: "user_already_exists",
            message: "Usuário já cadastrado",
            fields: { email: ["Este e-mail já está cadastrado"] }
          }, status: :conflict
        else
          render_validation_errors(registro, prefixo: registro.is_a?(Propriedade) ? "fazenda_" : "")
        end
      rescue StandardError => e
        # O motivo vai só para o log: a mensagem da exceção pode conter SQL e
        # nomes de tabelas, que não devem chegar ao navegador.
        Rails.logger.error("[signup] #{e.class}: #{e.message}\n#{e.backtrace&.first(8)&.join("\n")}")
        render json: {
          error: "signup_failed",
          message: "Erro interno ao criar a conta. Tente de novo em instantes."
        }, status: :internal_server_error
      end

      private

      # Técnico vê todas as fazendas e os dados de todos os produtores, então só
      # se cadastra com o código combinado (variável TECNICO_CONVITE). Sem a
      # variável, ninguém vira técnico pelo cadastro público.
      def convite_valido?
        esperado = ENV["TECNICO_CONVITE"].to_s
        return false if esperado.blank?

        ActiveSupport::SecurityUtils.secure_compare(fonte[:convite].to_s, esperado)
      end

      def fonte
        params[:user].present? ? params.require(:user) : params
      end

      def registration_params
        permitted = fonte.permit(:nome, :email, :senha, :password, :role, :tipo_usuario, :cpf_cnpj, :telefone)
        tipo = permitted[:tipo_usuario].presence || (permitted[:role].to_s.downcase == "tecnico" ? "TECNICO" : "PRODUTOR")

        {
          nome: permitted[:nome],
          email: permitted[:email],
          password: permitted[:senha].presence || permitted[:password],
          tipo_usuario: tipo,
          cpf_cnpj: permitted[:cpf_cnpj],
          telefone: permitted[:telefone]
        }
      end

      # Devolve os dados da fazenda ou nil (técnico, ou produtor que deixou para depois)
      def fazenda_params(user)
        return nil if user.tecnico?

        fazenda = fonte[:fazenda]
        if fazenda.present?
          dados = fazenda.permit(:nome, :municipio, :area_total, :latitude, :longitude).to_h.symbolize_keys
          return nil if dados[:nome].blank?

          return dados
        end

        # Compatibilidade: versões antigas mandavam só o nome em "propriedade"
        nome = fonte[:propriedade].to_s.strip
        return nil if nome.blank?

        { nome: nome, municipio: "Petrolina - PE", latitude: -9.3891, longitude: -40.5027, area_total: 100.00 }
      end

      def email_taken?(user)
        user.errors.details[:email]&.any? { |detail| detail[:error] == :taken }
      end
    end
  end
end
