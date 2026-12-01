require "test_helper"

# Recebimento de telemetria do ESP32 (01/12/2026): valores inválidos, reenvio, data no futuro e alertas sem repetição.
class Api::SensorTelemetriaTest < ActionDispatch::IntegrationTest
  setup do
    @produtor = User.create!(nome: "Produtor Um", email: "produtor1@fazenda.com", password: "senha1234", role: "proprietario")
    Cultura.create!(nome: "Manga", ciclo_medio_dias: 120, temperatura_min: 20, temperatura_max: 35, umidade_min: 40, umidade_max: 70)
    prop = Propriedade.create!(usuario: @produtor, nome: "Sitio Um", municipio: "Petrolina - PE", latitude: -9.39, longitude: -40.5, area_total: 10)
    lote = prop.lotes.create!(nome: "Lote A", area: 5, cultura: "Manga", data_plantio: Date.current - 30)
    @sensor = Sensor.create!(codigo: "ESP32-TELEM", lote: lote, status: "ATIVO")
  end

  def enviar(extra = {})
    post "/api/sensores/leitura", params: { codigo: "ESP32-TELEM", temperatura: 25.4, umidade: 55 }.merge(extra), as: :json
  end

  test "leitura normal e gravada" do
    assert_difference("LeituraSensor.count", 1) { enviar }
    assert_response :created
  end

  test "texto no lugar de numero e recusado (antes virava 0 grau)" do
    assert_no_difference("LeituraSensor.count") { enviar(temperatura: "abc") }
    assert_response :unprocessable_content
  end

  test "valor fora da faixa fisica do sensor e recusado" do
    [{ temperatura: -999 }, { temperatura: 120 }, { umidade: 140 }, { umidade: -5 }].each do |ruim|
      assert_no_difference("LeituraSensor.count") { enviar(ruim) }
      assert_response :unprocessable_content, "deveria recusar #{ruim.inspect}"
    end
  end

  test "virgula decimal e aceita" do
    enviar(temperatura: "25,7", umidade: "61,2")
    assert_response :created
    assert_in_delta 25.7, @sensor.leitura_sensores.last.temperatura.to_f, 0.001
  end

  test "reenvio da mesma leitura nao grava duas vezes" do
    hora = 5.minutes.ago.change(usec: 0).iso8601
    assert_difference("LeituraSensor.count", 1) do
      enviar(data_hora: hora)
      enviar(data_hora: hora)
    end
    assert_response :ok
    assert_equal "duplicada", response.parsed_body["status"]
  end

  test "leitura atrasada e aceita e leitura no futuro e recusada" do
    enviar(data_hora: 3.hours.ago.iso8601)
    assert_response :created
    assert_no_difference("LeituraSensor.count") { enviar(data_hora: 2.days.from_now.iso8601) }
    assert_response :unprocessable_content
  end

  test "varias leituras fora da faixa mantem um alerta aberto atualizado" do
    assert_difference("Alerta.count", 1) do
      enviar(temperatura: 38.0, data_hora: 3.minutes.ago.iso8601)
      enviar(temperatura: 39.5, data_hora: 2.minutes.ago.iso8601)
      enviar(temperatura: 40.1, data_hora: 1.minute.ago.iso8601)
    end
    alerta = @sensor.alertas.find_by(tipo: "TEMPERATURA_ALTA", resolvido: false)
    assert_includes alerta.mensagem, "40.1"

    # depois de resolvido, um novo desvio abre outro alerta
    alerta.update!(resolvido: true)
    assert_difference("Alerta.count", 1) { enviar(temperatura: 38.2) }
  end

  test "janela aceita nao e reaberta pela leitura seguinte" do
    @sensor.lote.historico_ativo.update!(data_plantio: Date.current - 100) # 83% do ciclo: gera janela
    enviar
    rec = @sensor.lote.recomendacao_colheitas.find_by!(status: "PENDENTE")
    rec.aceitar!
    assert_no_difference("RecomendacaoColheita.count") { enviar(temperatura: 26.1) }
    assert_equal 0, @sensor.lote.recomendacao_colheitas.where(status: "PENDENTE").count
  end

  test "janela rejeitada so volta depois de 7 dias" do
    @sensor.lote.historico_ativo.update!(data_plantio: Date.current - 100)
    enviar
    @sensor.lote.recomendacao_colheitas.find_by!(status: "PENDENTE").rejeitar!
    enviar(temperatura: 26.2)
    assert_equal 0, @sensor.lote.recomendacao_colheitas.where(status: "PENDENTE").count
    @sensor.lote.recomendacao_colheitas.update_all(data_atualizacao: 8.days.ago)
    enviar(temperatura: 26.3)
    assert_equal 1, @sensor.lote.recomendacao_colheitas.where(status: "PENDENTE").count
  end
end
