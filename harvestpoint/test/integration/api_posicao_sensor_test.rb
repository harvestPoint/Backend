require "test_helper"

# Ponto exato do sensor no mapa, marcado pelo técnico (28/11/2026).
class Api::PosicaoSensorTest < ActionDispatch::IntegrationTest
  QUADRADO = [[-9.3900, -40.5000], [-9.3900, -40.4991], [-9.3909, -40.4991], [-9.3909, -40.5000]].freeze

  setup do
    @produtor = User.create!(nome: "Produtor Um", email: "produtor1@fazenda.com", password: "senha1234", role: "proprietario")
    @tecnico = User.create!(nome: "Tecnica", email: "tecnica@fazenda.com", password: "senha1234", role: "tecnico")
    @h_produtor = { "Authorization" => "Bearer #{@produtor.issue_api_token!}" }
    @h_tecnico = { "Authorization" => "Bearer #{@tecnico.issue_api_token!}" }
    Cultura.create!(nome: "Manga", ciclo_medio_dias: 120, temperatura_min: 20, temperatura_max: 35, umidade_min: 40, umidade_max: 70)
    prop = Propriedade.create!(usuario: @produtor, nome: "Sitio Um", municipio: "Petrolina - PE", latitude: -9.39, longitude: -40.5, area_total: 10)
    @lote = prop.lotes.create!(nome: "Lote A", area: 1, cultura: "Manga", data_plantio: Date.current - 30, contorno: QUADRADO)
    @sensor = Sensor.create!(codigo: "ESP32-POS", lote: @lote, status: "ATIVO")
  end

  test "tecnico marca o ponto do sensor e ele volta na lista" do
    patch "/api/sensores/#{@sensor.id}/posicao", params: { latitude: -9.3904, longitude: -40.4995 }, headers: @h_tecnico, as: :json
    assert_response :ok
    assert_equal true, response.parsed_body["data"]["dentro_do_lote"]
    get "/api/sensores", headers: @h_produtor
    s = response.parsed_body["data"].first
    assert_in_delta(-9.3904, s["latitude"], 1e-6)
    assert_in_delta(-40.4995, s["longitude"], 1e-6)
  end

  test "ponto fora da area do lote e aceito mas sinalizado" do
    patch "/api/sensores/#{@sensor.id}/posicao", params: { latitude: -9.3950, longitude: -40.4995 }, headers: @h_tecnico, as: :json
    assert_response :ok
    assert_equal false, response.parsed_body["data"]["dentro_do_lote"]
  end

  test "produtor nao move o sensor" do
    patch "/api/sensores/#{@sensor.id}/posicao", params: { latitude: -9.3904, longitude: -40.4995 }, headers: @h_produtor, as: :json
    assert_response :forbidden
    assert_nil @sensor.reload.latitude
  end

  test "posicao invalida e recusada" do
    [{ latitude: "abc", longitude: 1 }, { latitude: -9.39 }, { latitude: 95, longitude: 0 }].each do |ruim|
      patch "/api/sensores/#{@sensor.id}/posicao", params: ruim, headers: @h_tecnico, as: :json
      assert_response :unprocessable_content, "deveria recusar #{ruim.inspect}"
    end
    assert_nil @sensor.reload.latitude
  end

  test "null volta o sensor para o centro do lote" do
    @sensor.update!(latitude: -9.3904, longitude: -40.4995)
    patch "/api/sensores/#{@sensor.id}/posicao", params: { latitude: nil, longitude: nil }, headers: @h_tecnico, as: :json
    assert_response :ok
    assert_nil @sensor.reload.latitude
    assert_nil @sensor.longitude
  end
end
