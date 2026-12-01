require "test_helper"

# Contorno da propriedade e dos lotes desenhado no mapa (27/11/2026).
class Api::ContornoTest < ActionDispatch::IntegrationTest
  # quadrado de ~100 m x ~100 m perto de Petrolina (≈ 0,99 ha)
  QUADRADO = [[-9.3900, -40.5000], [-9.3900, -40.4991], [-9.3909, -40.4991], [-9.3909, -40.5000]].freeze

  setup do
    @produtor = User.create!(nome: "Produtor Um", email: "produtor1@fazenda.com", password: "senha1234", role: "proprietario")
    @tecnico = User.create!(nome: "Tecnica", email: "tecnica@fazenda.com", password: "senha1234", role: "tecnico")
    @h_produtor = { "Authorization" => "Bearer #{@produtor.issue_api_token!}" }
    @h_tecnico = { "Authorization" => "Bearer #{@tecnico.issue_api_token!}" }
    Cultura.create!(nome: "Manga", ciclo_medio_dias: 120, temperatura_min: 20, temperatura_max: 35, umidade_min: 40, umidade_max: 70)
    @prop = Propriedade.create!(usuario: @produtor, nome: "Sitio Um", municipio: "Petrolina - PE", latitude: -9.39, longitude: -40.5, area_total: 10)
    @lote = @prop.lotes.create!(nome: "Lote A", area: 5, cultura: "Manga", data_plantio: Date.current - 30)
  end

  test "calculo da area do desenho em hectares" do
    assert_in_delta 0.99, ComContorno.area_ha(QUADRADO), 0.02
    assert_equal 0.0, ComContorno.area_ha(QUADRADO.first(2))
  end

  test "tecnico salva o contorno da propriedade e ele volta na lista" do
    patch "/api/propriedades/#{@prop.id}/contorno", params: { contorno: QUADRADO }, headers: @h_tecnico, as: :json
    assert_response :ok
    corpo = response.parsed_body["data"]
    assert_equal QUADRADO, corpo["contorno"]
    assert_in_delta 0.99, corpo["area_contorno_ha"], 0.02
    assert_equal 10.0, corpo["area_total"], "sem atualizar_area a área cadastrada não muda"

    get "/api/propriedades", headers: @h_produtor
    assert_equal QUADRADO, response.parsed_body["data"].first["contorno"]
  end

  test "com atualizar_area a area cadastrada passa a ser a do desenho" do
    patch "/api/lotes/#{@lote.id}/contorno", params: { contorno: QUADRADO, atualizar_area: true }, headers: @h_tecnico, as: :json
    assert_response :ok
    assert_in_delta 0.99, @lote.reload.area.to_f, 0.02
    assert_equal QUADRADO, @lote.contorno
  end

  test "produtor nao desenha o contorno" do
    patch "/api/propriedades/#{@prop.id}/contorno", params: { contorno: QUADRADO }, headers: @h_produtor, as: :json
    assert_response :forbidden
    patch "/api/lotes/#{@lote.id}/contorno", params: { contorno: QUADRADO }, headers: @h_produtor, as: :json
    assert_response :forbidden
    assert_nil @prop.reload.contorno
    assert_nil @lote.reload.contorno
  end

  test "contorno com formato errado e recusado" do
    [[[1, 2], [3, 4]], [["a", "b"], [1, 2], [3, 4]], [[200, 0], [201, 0], [201, 1]], "texto"].each do |ruim|
      patch "/api/propriedades/#{@prop.id}/contorno", params: { contorno: ruim }, headers: @h_tecnico, as: :json
      assert_response :unprocessable_content, "deveria recusar #{ruim.inspect}"
    end
    assert_nil @prop.reload.contorno
  end

  test "contorno null apaga o desenho" do
    @prop.update!(contorno: QUADRADO)
    patch "/api/propriedades/#{@prop.id}/contorno", params: { contorno: nil }, headers: @h_tecnico, as: :json
    assert_response :ok
    assert_nil @prop.reload.contorno
  end
end
