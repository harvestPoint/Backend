# Leituras enviadas pelo ESP32 (ou por um simulador) chegam sem login.
#
# - Com usuário logado (token Bearer), vale o token e ele só grava nos sensores que pode ver.
# - Sem login, o dispositivo precisa mandar o cabeçalho X-Dispositivo-Chave igual à variável
#   de ambiente DISPOSITIVO_CHAVE.
# - Sem DISPOSITIVO_CHAVE definida: aceito em desenvolvimento e teste (como antes);
#   em produção a entrada de leituras fica desligada até a chave ser configurada.
module DispositivoAutorizado
  extend ActiveSupport::Concern

  private

  def autorizar_dispositivo!
    @current_user = user_from_token
    return if @current_user

    chave = ENV["DISPOSITIVO_CHAVE"].to_s
    if chave.present?
      enviada = request.headers["X-Dispositivo-Chave"].to_s
      return if enviada.present? && ActiveSupport::SecurityUtils.secure_compare(enviada, chave)

      return render json: { error: "unauthenticated", message: "Chave do dispositivo ausente ou inválida" }, status: :unauthorized
    end

    return unless Rails.env.production?

    Rails.logger.warn("[dispositivo] leitura recusada: DISPOSITIVO_CHAVE não configurada")
    render json: { error: "ingestao_desativada", message: "Recebimento de leituras desativado no servidor" }, status: :service_unavailable
  end

  # sensores que esta requisição pode usar
  def sensores_do_dispositivo
    current_user ? current_user.sensores_visiveis : Sensor.all
  end

  # Criar sensor sozinho (no primeiro lote do banco, que pode ser de outra conta) só quando pedido
  # explicitamente com SENSOR_AUTOCADASTRO=sim fora de produção. Antes era ligado em todo ambiente de
  # desenvolvimento: um ESP32 com o código digitado errado mandava leituras para a fazenda de outra pessoa.
  # O normal é cadastrar o sensor na tela Sensores e usar o mesmo código no firmware.
  def autocadastro_de_sensor?
    !Rails.env.production? && current_user.nil? && ENV["SENSOR_AUTOCADASTRO"] == "sim"
  end
end
