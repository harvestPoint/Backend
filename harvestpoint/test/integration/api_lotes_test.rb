require "test_helper"

class Api::LotesTest < ActionDispatch::IntegrationTest
  setup do
    @user = User.create!(
      nome: "Abraao Freitas",
      email: "abraao@boavista.agro.br",
      password: "senha1234",
      role: "proprietario",
      propriedade: "Fazenda Boa Vista"
    )
    @other = User.create!(
      nome: "Outro",
      email: "outro@fazenda.com",
      password: "senha1234",
      role: "tecnico",
      propriedade: "Outra Fazenda"
    )
    @token = @user.issue_api_token!
    @headers = { "Authorization" => "Bearer #{@token}" }
  end

  test "criar lote" do
    assert_difference("Lote.count", 1) do
      post "/api/lotes", params: lote_payload, headers: @headers, as: :json
    end

    assert_response :created
    body = JSON.parse(response.body)
    assert_equal "Lote A1", body.dig("data", "codigo")
    assert_equal @user.id, Lote.last.user_id
  end

  test "listar lotes" do
    @user.lotes.create!(lote_attributes)
    @other.lotes.create!(lote_attributes.merge(codigo: "Lote Z9", propriedade: "Outra Fazenda"))

    get "/api/lotes", headers: @headers, as: :json

    assert_response :ok
    data = JSON.parse(response.body)["data"]
    assert_equal 1, data.length
    assert_equal "Lote A1", data.first["codigo"]
  end

  test "buscar lote especifico" do
    lote = @user.lotes.create!(lote_attributes)

    get "/api/lotes/#{lote.id}", headers: @headers, as: :json

    assert_response :ok
    assert_equal lote.id, JSON.parse(response.body).dig("data", "id")
  end

  test "atualizar lote" do
    lote = @user.lotes.create!(lote_attributes)

    patch "/api/lotes/#{lote.id}", params: { status: "FINALIZADO", area_ha: 90 }, headers: @headers, as: :json

    assert_response :ok
    assert_equal "FINALIZADO", JSON.parse(response.body).dig("data", "status")
    assert_equal 90.0, JSON.parse(response.body).dig("data", "area_ha")

    # O valor tem que continuar o mesmo depois de "recarregar a página"
    get "/api/lotes/#{lote.id}", headers: @headers, as: :json
    assert_equal "FINALIZADO", JSON.parse(response.body).dig("data", "status")
    assert_equal 90.0, JSON.parse(response.body).dig("data", "area_ha")
  end

  test "status desconhecido vira ATIVO em vez de falhar calado" do
    lote = @user.lotes.create!(lote_attributes)

    patch "/api/lotes/#{lote.id}", params: { status: "em_manejo" }, headers: @headers, as: :json

    assert_response :ok
    assert_equal "ATIVO", JSON.parse(response.body).dig("data", "status")
  end

  test "editar cultura e data de plantio persiste" do
    lote = @user.lotes.create!(lote_attributes)

    patch "/api/lotes/#{lote.id}", params: { cultura: "Uva", data_plantio: "2025-01-10" }, headers: @headers, as: :json
    assert_response :ok

    get "/api/lotes/#{lote.id}", headers: @headers, as: :json
    body = JSON.parse(response.body)["data"]
    assert_equal "Uva", body["cultura"]
    assert_equal "2025-01-10", body["data_plantio"]
  end

  test "nao move lote para propriedade de outra conta" do
    lote = @user.lotes.create!(lote_attributes)
    alheia = @other.propriedades.first

    patch "/api/lotes/#{lote.id}", params: { propriedade_id: alheia.id }, headers: @headers, as: :json

    assert_response :unprocessable_content
    assert_not_equal alheia.id, lote.reload.propriedade_id
  end

  test "nao cria lote na propriedade de outra conta" do
    alheia = @other.propriedades.first

    assert_no_difference("alheia.lotes.count") do
      post "/api/lotes", params: lote_payload.merge(propriedade_id: alheia.id), headers: @headers, as: :json
    end

    assert_response :unprocessable_content
  end

  test "nao toma o sensor de outra conta pelo codigo" do
    lote_alheio = @other.lotes.create!(lote_attributes.merge(codigo: "Lote Z9", sensor_vinculado: "ALHEIO-01"))
    sensor = Sensor.find_by!(codigo: "ALHEIO-01")

    post "/api/lotes", params: lote_payload.merge(codigo: "Lote B2", sensor_vinculado: "ALHEIO-01"), headers: @headers, as: :json

    assert_response :unprocessable_content
    assert_equal lote_alheio.id, sensor.reload.lote_id
  end

  test "criar e editar com propriedade_id grava cultura, plantio e status" do
    prop = @user.propriedades.first

    post "/api/lotes", params: { codigo: "Lote P1", propriedade_id: prop.id, cultura: "Uva", area_ha: 12.5, data_plantio: "2026-06-01", status: "ATIVO" }, headers: @headers, as: :json
    assert_response :created
    id = JSON.parse(response.body).dig("data", "id")

    patch "/api/lotes/#{id}", params: { codigo: "Lote P1", propriedade_id: prop.id, cultura: "Manga", area_ha: 8, data_plantio: "2026-05-02", status: "FINALIZADO" }, headers: @headers, as: :json
    assert_response :ok

    get "/api/lotes/#{id}", headers: @headers, as: :json
    body = JSON.parse(response.body)["data"]
    assert_equal "Manga", body["cultura"]
    assert_equal "2026-05-02", body["data_plantio"]
    assert_equal "FINALIZADO", body["status"]
    assert_equal 8.0, body["area_ha"]
  end

  test "detalhe do lote traz leituras e alertas sem repetir" do
    lote = @user.lotes.create!(lote_attributes)
    sensor = lote.sensores.first
    3.times { |i| sensor.leitura_sensores.create!(temperatura: 25 + i, umidade: 60, data_hora: i.minutes.ago) }
    2.times { |i| sensor.alertas.create!(tipo: "TEMPERATURA_ALTA", mensagem: "teste #{i}", data_hora: i.minutes.ago, resolvido: false) }

    get "/api/lotes/#{lote.id}", headers: @headers, as: :json

    body = JSON.parse(response.body)["data"]
    ids_leituras = body["leituras"].map { |l| l["id"] }
    ids_alertas = body["alertas_recentes"].map { |a| a["id"] }
    assert_equal ids_leituras.uniq, ids_leituras
    assert_equal ids_alertas.uniq, ids_alertas
    assert_equal sensor.leitura_sensores.count, ids_leituras.size
  end

  test "excluir lote" do
    lote = @user.lotes.create!(lote_attributes)

    assert_difference("Lote.count", -1) do
      delete "/api/lotes/#{lote.id}", headers: @headers, as: :json
    end

    assert_response :ok
  end

  test "lote inexistente" do
    get "/api/lotes/999999", headers: @headers, as: :json

    assert_response :not_found
    assert_equal "not_found", JSON.parse(response.body)["error"]
  end

  test "dados invalidos" do
    post "/api/lotes", params: lote_payload.merge(codigo: "", area_ha: -1, status: "xyz"), headers: @headers, as: :json

    assert_response :unprocessable_content
    assert_equal "invalid_data", JSON.parse(response.body)["error"]
  end

  test "nao acessa lote de outro usuario" do
    lote = @other.lotes.create!(lote_attributes.merge(codigo: "Lote Z9"))

    get "/api/lotes/#{lote.id}", headers: @headers, as: :json

    assert_response :not_found
  end

  test "lotes exigem autenticacao" do
    get "/api/lotes", as: :json

    assert_response :unauthorized
  end

  private

  def lote_attributes
    {
      codigo: "Lote A1",
      propriedade: "Fazenda Boa Vista",
      cultura: "Manga",
      variedade: "Tommy Atkins",
      area_ha: 120,
      data_plantio: Date.new(2024, 3, 15),
      sensor_vinculado: "IOT-001",
      status: "ativo"
    }
  end

  def lote_payload
    lote_attributes.merge(data_plantio: "2024-03-15")
  end
end
