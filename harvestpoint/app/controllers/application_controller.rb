class ApplicationController < ActionController::API
  include Authenticatable

  # Contador do rate_limit do login. Fica na memória do processo porque o cache
  # de produção (Solid Cache) precisa de um banco próprio. Nos testes fica
  # desligado: a suíte faz muitos logins seguidos com o mesmo e-mail.
  LIMITE_TENTATIVAS_STORE = Rails.env.test? ? ActiveSupport::Cache::NullStore.new : ActiveSupport::Cache::MemoryStore.new

  rescue_from ActiveRecord::RecordNotFound, with: :render_not_found
  rescue_from ActionDispatch::Http::Parameters::ParseError, with: :render_bad_request
  rescue_from ActionController::BadRequest, with: :render_bad_request
  rescue_from ActionController::ParameterMissing, with: :render_parameter_missing

  private

  def render_not_found(_exception = nil)
    render json: { error: "not_found", message: "Recurso inexistente" }, status: :not_found
  end

  def render_bad_request(_exception = nil)
    render json: { error: "bad_request", message: "Corpo da requisição JSON inválido" }, status: :bad_request
  end

  def render_parameter_missing(exception)
    render json: { error: "param_missing", message: exception.message }, status: :bad_request
  end

  def render_proibido(mensagem = "Você não tem permissão para esta ação")
    render json: { error: "forbidden", message: mensagem }, status: :forbidden
  end

  def render_muitas_tentativas
    render json: {
      error: "too_many_requests",
      message: "Muitas tentativas seguidas. Espere alguns minutos e tente de novo."
    }, status: :too_many_requests
  end

  def somente_tecnico!
    render_proibido("Apenas técnicos podem fazer esta alteração") unless current_user&.tecnico?
  end

  # fields = erros separados por campo, para o front mostrar embaixo de cada input
  def render_validation_errors(record, prefixo: "")
    render json: {
      error: "invalid_data",
      message: "Dados inválidos",
      details: record.errors.full_messages,
      fields: record.errors.to_hash(true).transform_keys { |campo| "#{prefixo}#{campo}" }
    }, status: :unprocessable_content
  end
end
