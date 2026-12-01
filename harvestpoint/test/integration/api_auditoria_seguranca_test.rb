require "test_helper"

# Correções da auditoria de 26/11/2026: chave do dispositivo, cotações só do técnico,
# validade do token, limite de senha e erros que viravam 500.
class Api::AuditoriaSegurancaTest < ActionDispatch::IntegrationTest
  setup do
    @produtor = User.create!(nome: "Produtor Um", email: "produtor1@fazenda.com", password: "senha1234", role: "proprietario")
    @vizinho = User.create!(nome: "Produtor Dois", email: "produtor2@fazenda.com", password: "senha1234", role: "proprietario")
    @tecnico = User.create!(nome: "Tecnica", email: "tecnica@fazenda.com", password: "senha1234", role: "tecnico")
    @h_produtor = { "Authorization" => "Bearer #{@produtor.issue_api_token!}" }
    @h_vizinho = { "Authorization" => "Bearer #{@vizinho.issue_api_token!}" }
    @h_tecnico = { "Authorization" => "Bearer #{@tecnico.issue_api_token!}" }
    @cultura = Cultura.create!(nome: "Manga", ciclo_medio_dias: 120, temperatura_min: 20, temperatura_max: 35, umidade_min: 40, umidade_max: 70)
    prop = Propriedade.create!(usuario: @produtor, nome: "Sitio Um", municipio: "Petrolina - PE", latitude: -9.39, longitude: -40.5, area_total: 10)
    lote = prop.lotes.create!(nome: "Lote A", area: 5, cultura: "Manga", data_plantio: Date.current - 30)
    @sensor = Sensor.create!(codigo: "ESP32-AUDIT", lote: lote, status: "ATIVO")
  end

  teardown { ENV.delete("DISPOSITIVO_CHAVE") }

  test "com DISPOSITIVO_CHAVE definida, leitura sem a chave e recusada" do
    ENV["DISPOSITIVO_CHAVE"] = "chave-de-teste-123"
    assert_no_difference("LeituraSensor.count") do
      post "/api/sensores/leitura", params: { codigo: "ESP32-AUDIT", temperatura: 25, umidade: 50 }, as: :json
    end
    assert_response :unauthorized

    post "/api/sensores/leitura", params: { codigo: "ESP32-AUDIT", temperatura: 25, umidade: 50 },
         headers: { "X-Dispositivo-Chave" => "errada" }, as: :json
    assert_response :unauthorized
  end

  test "com a chave certa, o dispositivo grava a leitura" do
    ENV["DISPOSITIVO_CHAVE"] = "chave-de-teste-123"
    assert_difference("LeituraSensor.count", 1) do
      post "/api/sensores/leitura", params: { codigo: "ESP32-AUDIT", temperatura: 25, umidade: 50 },
           headers: { "X-Dispositivo-Chave" => "chave-de-teste-123" }, as: :json
    end
    assert_response :created
  end

  test "usuario logado nao grava leitura no sensor de outra conta" do
    assert_no_difference("LeituraSensor.count") do
      post "/api/leituras", params: { sensor_id: @sensor.id, temperatura: 25, umidade: 50 }, headers: @h_vizinho, as: :json
    end
    assert_response :not_found
  end

  test "usuario logado grava leitura no proprio sensor (simular leitura)" do
    assert_difference("LeituraSensor.count", 1) do
      post "/api/leituras", params: { sensor_id: @sensor.id, temperatura: 25, umidade: 50 }, headers: @h_produtor, as: :json
    end
    assert_response :created
  end

  test "data_hora invalida responde 400 e nao 500" do
    post "/api/leituras", params: { sensor_id: @sensor.id, temperatura: 25, umidade: 50, data_hora: "2026-13-45T99:99" },
         headers: @h_produtor, as: :json
    assert_includes [400, 422], response.status
  end

  test "produtor nao registra cotacao de mercado" do
    assert_no_difference("PrecoMercado.count") do
      post "/api/mercado", params: { cultura_id: @cultura.id, preco_medio: 5.5 }, headers: @h_produtor, as: :json
    end
    assert_response :forbidden
  end

  test "tecnico registra cotacao e dado invalido vira 422, nao 500" do
    post "/api/mercado", params: { cultura_id: @cultura.id, preco_medio: 5.5 }, headers: @h_tecnico, as: :json
    assert_response :created

    post "/api/mercado", params: { cultura_id: 999_999, preco_medio: 0 }, headers: @h_tecnico, as: :json
    assert_response :unprocessable_content
  end

  test "token vencido deixa de valer" do
    @produtor.update_columns(api_token_gerado_em: 31.days.ago)
    get "/api/auth/me", headers: @h_produtor, as: :json
    assert_response :unauthorized
  end

  test "trocar a senha pelo link encerra a sessao aberta" do
    post "/api/auth/senha/esqueci", params: { email: @produtor.email }, as: :json
    assert_response :ok
    token = SecureRandom.urlsafe_base64(32)
    @produtor.update_columns(reset_senha_digest: Usuario.digest_token(token), reset_senha_enviado_em: Time.current)

    post "/api/auth/senha/redefinir", params: { token: token, senha: "novaSenha123" }, as: :json
    assert_response :ok
    get "/api/auth/me", headers: @h_produtor, as: :json
    assert_response :unauthorized
    assert @produtor.reload.authenticate("novaSenha123")

    # link de uso unico
    post "/api/auth/senha/redefinir", params: { token: token, senha: "outraSenha123" }, as: :json
    assert_response :unprocessable_entity
  end

  test "esqueci a senha responde igual para e-mail sem conta" do
    post "/api/auth/senha/esqueci", params: { email: "ninguem@x.com" }, as: :json
    sem_conta = JSON.parse(response.body)["message"]
    post "/api/auth/senha/esqueci", params: { email: @produtor.email }, as: :json
    assert_equal sem_conta, JSON.parse(response.body)["message"]
  end

  test "CSV nao deixa nome de lote virar formula no Excel" do
    @sensor.lote.update_columns(nome: "=HYPERLINK(\"http://x\")")
    @sensor.leitura_sensores.create!(temperatura: 25, umidade: 50, data_hora: Time.current)
    get "/api/leituras", params: { format: "csv" }, headers: @h_produtor
    assert_response :ok
    linha = response.body.lines[1]
    assert_includes linha, "\"'=HYPERLINK"
  end

  test "lista de lotes traz ultima leitura, alertas e recomendacao sem mudar o formato" do
    @sensor.leitura_sensores.create!(temperatura: 40, umidade: 50, data_hora: Time.current) # acima do limite: gera alerta
    get "/api/lotes", headers: @h_produtor, as: :json
    lote = JSON.parse(response.body)["data"].first
    assert_equal 40.0, lote["ultima_temperatura"]
    assert_operator lote["alertas_ativos_count"], :>=, 1
    assert_equal "Manga", lote["cultura"]
    assert_equal 1, lote["sensores_count"]
  end

  test "senha acima de 72 bytes e recusada" do
    u = User.new(nome: "X", email: "x@x.com", password: "a" * 73, role: "proprietario")
    assert_not u.valid?
    assert u.errors[:password].any?
  end
end
