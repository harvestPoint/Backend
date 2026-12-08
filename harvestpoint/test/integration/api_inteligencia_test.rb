require "test_helper"
require "socket"

class Api::InteligenciaTest < ActionDispatch::IntegrationTest
  setup do
    @produtor = Usuario.create!(
      nome: "Produtor Analise",
      email: "produtor.ia@fazenda.com",
      password: "senha1234",
      tipo_usuario: "PRODUTOR",
      cpf_cnpj: "111.222.333-44",
      telefone: "(87) 98888-0001"
    )
    @outro_produtor = Usuario.create!(
      nome: "Outro Produtor",
      email: "outro.ia@fazenda.com",
      password: "senha1234",
      tipo_usuario: "PRODUTOR",
      cpf_cnpj: "555.666.777-88",
      telefone: "(87) 98888-0002"
    )
    @tecnico = Usuario.create!(
      nome: "Tecnica Analise",
      email: "tecnica.ia@fazenda.com",
      password: "senha1234",
      tipo_usuario: "TECNICO",
      cpf_cnpj: "999.888.777-66",
      telefone: "(87) 98888-0003"
    )

    @prop = @produtor.propriedades.create!(
      nome: "Fazenda Vale Sul",
      municipio: "Petrolina - PE",
      latitude: -9.3891,
      longitude: -40.5027,
      area_total: 120.0
    )
    @prop_outro = @outro_produtor.propriedades.create!(
      nome: "Sitio Externo",
      municipio: "Juazeiro - BA",
      latitude: -9.4167,
      longitude: -40.5033,
      area_total: 80.0
    )

    @manga = Cultura.create!(
      nome: "Manga Palmer",
      ciclo_medio_dias: 120,
      temperatura_min: 22.0,
      temperatura_max: 36.0,
      umidade_min: 40.0,
      umidade_max: 70.0
    )
    @lote = @prop.lotes.create!(nome: "Lote A1", area: 45.0)
    @lote_outro = @prop_outro.lotes.create!(nome: "Lote Z9", area: 20.0)

    HistoricoCultivo.create!(lote: @lote, cultura: @manga, data_plantio: 95.days.ago.to_date, status: "ATIVO")
    HistoricoCultivo.create!(lote: @lote_outro, cultura: @manga, data_plantio: 80.days.ago.to_date, status: "ATIVO")

    @sensor = @lote.sensores.create!(codigo: "AA:11:22:33:44:01", status: "ATIVO")
    @sensor_outro = @lote_outro.sensores.create!(codigo: "AA:11:22:33:44:02", status: "ATIVO")

    6.times do |i|
      @sensor.leitura_sensores.create!(
        temperatura: 28.0 + (i * 0.5),
        umidade: 55.0,
        data_hora: (6 - i).hours.ago
      )
    end
    @sensor_outro.leitura_sensores.create!(temperatura: 31.0, umidade: 50.0, data_hora: 1.hour.ago)

    PrecoMercado.create!(cultura: @manga, preco_medio: 15.5, moeda: "BRL", data_cotacao: Date.current)

    @h_produtor = { "Authorization" => "Bearer #{@produtor.issue_api_token!}" }
    @h_tecnico = { "Authorization" => "Bearer #{@tecnico.issue_api_token!}" }
  end

  test "exige autenticacao para consultar analise de inteligencia" do
    get "/api/inteligencia/analise", as: :json
    assert_response :unauthorized
  end

  test "bloqueia acesso de produtor a propriedade ou lote de outra conta" do
    get "/api/inteligencia/analise", params: { propriedade_id: @prop_outro.id }, headers: @h_produtor, as: :json
    assert_response :not_found

    get "/api/inteligencia/analise", params: { lote_id: @lote_outro.id }, headers: @h_produtor, as: :json
    assert_response :not_found
  end

  test "payload builder respeita RBAC de produtor vs tecnico" do
    payload_produtor = AnalisePayloadBuilder.new(usuario: @produtor).construir
    assert_equal [ @lote.id ], payload_produtor[:lotes].map { |l| l[:id] }
    assert_equal 6, payload_produtor[:leituras].size

    payload_tecnico = AnalisePayloadBuilder.new(usuario: @tecnico).construir
    assert_equal 2, payload_tecnico[:lotes].size
    assert_equal 7, payload_tecnico[:leituras].size
  end

  test "retorna 503 amigavel quando servico Python esta indisponivel" do
    anterior = ENV["BACKEND_IA_URL"]
    ENV["BACKEND_IA_URL"] = "http://127.0.0.1:59999"

    get "/api/inteligencia/analise", headers: @h_produtor, as: :json
    assert_response :service_unavailable
    body = JSON.parse(response.body)
    assert_equal "ia_service_unavailable", body["error"]
    assert_not_includes body["message"].to_s, "TOKEN"
  ensure
    ENV["BACKEND_IA_URL"] = anterior
  end

  test "integra via HTTP com servico de IA enviando payload RBAC e token de servico" do
    recebido = {}
    servidor = TCPServer.new("127.0.0.1", 0)
    port = servidor.addr[1]

    thread = Thread.new do
      sock = servidor.accept
      request_line = sock.gets
      headers = {}
      while (line = sock.gets)
        line = line.strip
        break if line.empty?

        k, v = line.split(":", 2)
        headers[k.downcase] = v.strip if k && v
      end
      len = headers["content-length"].to_i
      raw_body = len.positive? ? sock.read(len) : "{}"
      recebido[:request] = request_line
      recebido[:token] = headers["x-service-token"]
      recebido[:body] = JSON.parse(raw_body)

      resp_json = JSON.generate({
        data_analise: Time.current.iso8601,
        origem_dados: recebido[:body]["origem_dados"],
        dados_sinteticos: false,
        qualidade_dados: { total_leituras_validas: recebido[:body]["leituras"].size },
        analise_climatica: { temperatura: { media: 29.2 } },
        recomendacoes_colheita: [ { lote_id: @lote.id, classificacao: "favoravel" } ],
        recomendacoes_exportacao: [ { lote_id: @lote.id, compatibilidade: "incompleta" } ]
      })

      sock.write("HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: #{resp_json.bytesize}\r\nConnection: close\r\n\r\n#{resp_json}")
      sock.close
    end

    url_ant = ENV["BACKEND_IA_URL"]
    tok_ant = ENV["BACKEND_IA_TOKEN"]
    ENV["BACKEND_IA_URL"] = "http://127.0.0.1:#{port}"
    ENV["BACKEND_IA_TOKEN"] = "token-integracao-rails"

    get "/api/inteligencia/analise", headers: @h_produtor, as: :json
    assert_response :ok

    body = JSON.parse(response.body)
    assert_equal "token-integracao-rails", recebido[:token]
    assert_equal "banco_rails", recebido.dig(:body, "origem_dados")
    assert_equal [ @lote.id ], recebido.dig(:body, "lotes").map { |l| l["id"] }
    assert_equal "favoravel", body.dig("data", "recomendacoes_colheita", 0, "classificacao")
  ensure
    ENV["BACKEND_IA_URL"] = url_ant
    ENV["BACKEND_IA_TOKEN"] = tok_ant
    servidor&.close
    thread&.join(2)
  end
end
