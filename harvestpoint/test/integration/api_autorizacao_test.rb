require "test_helper"

# Um usuário não pode alterar dados de outro, nem virar técnico sozinho.
class Api::AutorizacaoTest < ActionDispatch::IntegrationTest
  setup do
    @produtor = User.create!(nome: "Produtor Um", email: "produtor1@fazenda.com", password: "senha1234", role: "proprietario")
    @vizinho = User.create!(nome: "Produtor Dois", email: "produtor2@fazenda.com", password: "senha1234", role: "proprietario")
    @tecnico = User.create!(nome: "Tecnica", email: "tecnica@fazenda.com", password: "senha1234", role: "tecnico")
    @h_produtor = { "Authorization" => "Bearer #{@produtor.issue_api_token!}" }
    @h_tecnico = { "Authorization" => "Bearer #{@tecnico.issue_api_token!}" }
    @cultura = Cultura.create!(nome: "Manga", ciclo_medio_dias: 120, temperatura_min: 20, temperatura_max: 35, umidade_min: 40, umidade_max: 70)
  end

  test "produtor atualiza o proprio perfil e o valor persiste" do
    patch "/api/usuarios/me", params: { nome: "Produtor Renomeado", telefone: "(87) 98888-1111" }, headers: @h_produtor, as: :json

    assert_response :ok
    get "/api/auth/me", headers: @h_produtor, as: :json
    assert_equal "Produtor Renomeado", JSON.parse(response.body).dig("data", "user", "nome")
    assert_equal "(87) 98888-1111", JSON.parse(response.body).dig("data", "user", "telefone")
  end

  test "produtor nao altera a conta de outro produtor" do
    patch "/api/usuarios/#{@vizinho.id}", params: { email: "roubado@x.com", senha: "nova12345" }, headers: @h_produtor, as: :json

    assert_response :forbidden
    assert_equal "produtor2@fazenda.com", @vizinho.reload.email
    assert @vizinho.authenticate("senha1234")
  end

  test "produtor nao vira tecnico sozinho" do
    patch "/api/usuarios/me", params: { tipo_usuario: "TECNICO" }, headers: @h_produtor, as: :json

    assert_response :forbidden
    assert_equal "PRODUTOR", @produtor.reload.tipo_usuario
  end

  test "tecnico nao troca a senha de outra conta" do
    patch "/api/usuarios/#{@produtor.id}", params: { senha: "nova12345" }, headers: @h_tecnico, as: :json

    assert_response :forbidden
    assert @produtor.reload.authenticate("senha1234")
  end

  test "lista de usuarios: produtor ve so a propria conta, tecnico ve todas" do
    get "/api/usuarios", headers: @h_produtor, as: :json
    assert_equal [@produtor.id], JSON.parse(response.body)["data"].map { |u| u["id"] }

    get "/api/usuarios", params: { tipo: "PRODUTOR" }, headers: @h_tecnico
    ids = JSON.parse(response.body)["data"].map { |u| u["id"] }
    assert_includes ids, @produtor.id
    assert_includes ids, @vizinho.id
  end

  test "produtor nao edita nem apaga cultura do catalogo" do
    patch "/api/culturas/#{@cultura.id}", params: { nome: "Hackeada" }, headers: @h_produtor, as: :json
    assert_response :forbidden

    delete "/api/culturas/#{@cultura.id}", headers: @h_produtor, as: :json
    assert_response :forbidden
    assert_equal "Manga", @cultura.reload.nome
  end

  test "tecnico edita cultura e o valor persiste" do
    patch "/api/culturas/#{@cultura.id}", params: { temperatura_max: 36.5 }, headers: @h_tecnico, as: :json
    assert_response :ok

    get "/api/culturas/#{@cultura.id}", headers: @h_tecnico, as: :json
    assert_equal 36.5, JSON.parse(response.body).dig("data", "temperatura_max")
  end

  test "cultura com faixa invertida e recusada" do
    patch "/api/culturas/#{@cultura.id}", params: { temperatura_min: 40, temperatura_max: 30 }, headers: @h_tecnico, as: :json

    assert_response :unprocessable_content
  end

  test "cultura em uso por lote nao e apagada" do
    @produtor.lotes.create!(codigo: "Lote A1", cultura: "Manga", area_ha: 10, data_plantio: Date.new(2025, 1, 1))

    delete "/api/culturas/#{@cultura.id}", headers: @h_tecnico, as: :json

    assert_response :conflict
    assert Cultura.exists?(@cultura.id)
  end

  test "sensor nao vai para lote de outra conta" do
    lote_vizinho = @vizinho.lotes.create!(codigo: "Lote V1", area_ha: 10)

    post "/api/sensores", params: { codigo: "ESP32-ZZ", lote_id: lote_vizinho.id }, headers: @h_produtor, as: :json

    assert_response :unprocessable_content
    assert_nil Sensor.find_by(codigo: "ESP32-ZZ")
  end

  test "trocar a propria senha pede a senha atual" do
    patch "/api/usuarios/me", params: { senha: "outrasenha99" }, headers: @h_produtor, as: :json
    assert_response :unprocessable_content
    patch "/api/usuarios/me", params: { senha: "outrasenha99", senha_atual: "errada000" }, headers: @h_produtor, as: :json
    assert_response :unprocessable_content
    assert @produtor.reload.authenticate("senha1234")

    patch "/api/usuarios/me", params: { senha: "outrasenha99", senha_atual: "senha1234" }, headers: @h_produtor, as: :json
    assert_response :ok
    assert @produtor.reload.authenticate("outrasenha99")
  end
end
