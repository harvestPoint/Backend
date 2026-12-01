require "test_helper"

# Cópia salva das APIs externas (28/11/2026): com cópia, a tela não espera a API externa.
class ApiExternaCacheTest < ActiveSupport::TestCase
  CHAVE = "teste_cache_#{Process.pid}".freeze

  setup { @arquivo = ApiExterna::CACHE_DIR.join("#{CHAVE}.json") }
  teardown { FileUtils.rm_f(@arquivo) }

  def salvar_copia(dados, horas_atras)
    FileUtils.mkdir_p(ApiExterna::CACHE_DIR)
    File.write(@arquivo, JSON.generate({ "dados" => dados, "atualizado_em" => horas_atras.hours.ago.iso8601 }))
  end

  test "copia vencida volta na hora, sem esperar a API" do
    salvar_copia({ "valor" => 1 }, 72)
    chamou = false
    inicio = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    r = ApiExterna.com_cache(CHAVE, validade_horas: 48) { chamou = true; sleep 5; { "valor" => 2 } }
    assert_operator Process.clock_gettime(Process::CLOCK_MONOTONIC) - inicio, :<, 1
    assert_equal false, chamou
    assert_equal "cache", r[:fonte]
    assert_equal 1, r[:dados]["valor"]
  end

  test "copia dentro da validade nao chama a API" do
    salvar_copia({ "valor" => 1 }, 1)
    r = ApiExterna.com_cache(CHAVE, validade_horas: 48) { flunk "não deveria chamar a API" }
    assert_equal 1, r[:dados]["valor"]
  end

  test "sem copia busca na API e guarda o resultado" do
    r = ApiExterna.com_cache(CHAVE, validade_horas: 48) { { "valor" => 3 } }
    assert_equal "api", r[:fonte]
    assert_equal 3, JSON.parse(File.read(@arquivo))["dados"]["valor"]
  end

  test "sem copia e com a API fora do ar o erro chega para a tela tratar" do
    assert_raises(ApiExterna::Erro) { ApiExterna.com_cache(CHAVE) { raise ApiExterna::Erro, "HTTP 500" } }
    assert_raises(ApiExterna::Erro) { ApiExterna.com_cache(CHAVE) { raise Timeout::Error, "lento" } }
  end
end
