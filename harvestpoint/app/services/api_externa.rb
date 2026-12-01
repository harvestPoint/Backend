require "net/http"
require "json"
require "fileutils"

# Ajudante para chamar APIs públicas (Comex Stat, Banco Central).
# - Guarda a última resposta boa em tmp/cache/harvestpoint/<chave>.json
# - Se a API cair, devolve a cópia salva (com a data em que foi buscada)
# - Se o certificado SSL falhar (comum no Windows), tenta de novo sem verificar,
#   porque são dados públicos e só de leitura.
module ApiExterna
  class Erro < StandardError; end

  CACHE_DIR = Rails.root.join("tmp", "cache", "harvestpoint")
  TIMEOUT = 15
  # Segundos mínimos entre duas chamadas ao MESMO site (evita o erro 429 "muitas requisições").
  # O Comex Stat aceita só 1 chamada a cada ~10 segundos (testado em 13/10/2026).
  INTERVALOS = { "api-comexstat.mdic.gov.br" => 11.0 }.freeze
  INTERVALO_PADRAO = 1.0
  TENTATIVAS = 3
  TRAVA = Mutex.new
  # Depois de uma falha da API, espera este tempo antes de tentar atualizar a cópia de novo
  ESPERA_APOS_FALHA = 30.minutes
  TRAVA_ATUALIZACAO = Mutex.new

  module_function

  # Retorna { dados:, fonte: "api" | "cache", atualizado_em: }
  # valido: regra para aceitar um resultado (uma resposta vazia nunca é guardada nem reaproveitada)
  #
  # Com cópia salva, a resposta sai na hora: se a cópia venceu, a atualização roda em segundo plano
  # (uma por chave, e não antes de ESPERA_APOS_FALHA depois de uma falha). Antes, a tela esperava a API
  # externa a cada visita — com o Comex Stat fora do ar eram dezenas de segundos por abertura.
  # Só quem ainda não tem cópia nenhuma espera a API.
  def com_cache(chave, validade_horas: 12, valido: ->(_dados) { true }, &buscar)
    arquivo = CACHE_DIR.join("#{chave}.json")
    salvo = ler_cache(arquivo)
    salvo = nil if salvo && !valido.call(salvo["dados"])

    if salvo
      vencida = Time.iso8601(salvo["atualizado_em"]) <= validade_horas.hours.ago
      atualizar_em_segundo_plano(chave, arquivo, valido, buscar) if vencida
      return { dados: salvo["dados"], fonte: "cache", atualizado_em: salvo["atualizado_em"] }
    end

    buscar_e_salvar(chave, arquivo, valido, buscar)
  rescue Erro
    raise
  rescue StandardError => e
    Rails.logger.warn("[ApiExterna] #{chave}: #{e.class} #{e.message}")
    raise Erro, e.message
  end

  def buscar_e_salvar(chave, arquivo, valido, buscar)
    dados = JSON.parse(JSON.generate(buscar.call)) # chaves sempre em texto, igual ao que vem do cache
    raise Erro, "a API respondeu, mas sem dados utilizáveis" unless valido.call(dados)

    agora = Time.current.iso8601
    FileUtils.mkdir_p(CACHE_DIR)
    File.write(arquivo, JSON.generate({ "dados" => dados, "atualizado_em" => agora }))
    TRAVA_ATUALIZACAO.synchronize { falhas.delete(chave) }
    { dados: dados, fonte: "api", atualizado_em: agora }
  end

  # Atualiza a cópia vencida sem prender a requisição de quem abriu a tela
  def atualizar_em_segundo_plano(chave, arquivo, valido, buscar)
    return if Rails.env.test? # nos testes nada sai para a internet

    TRAVA_ATUALIZACAO.synchronize do
      return if atualizando.include?(chave)
      return if (falhou = falhas[chave]) && falhou > ESPERA_APOS_FALHA.ago

      atualizando << chave
    end

    Thread.new do
      Rails.application.executor.wrap do
        buscar_e_salvar(chave, arquivo, valido, buscar)
        Rails.logger.info("[ApiExterna] #{chave}: cópia atualizada em segundo plano")
      rescue StandardError => e
        TRAVA_ATUALIZACAO.synchronize { falhas[chave] = Time.current }
        Rails.logger.warn("[ApiExterna] #{chave}: atualização falhou (#{e.class} #{e.message}); usando a cópia salva e tentando de novo em #{ESPERA_APOS_FALHA.inspect}")
      ensure
        TRAVA_ATUALIZACAO.synchronize { atualizando.delete(chave) }
      end
    end
  end

  def atualizando
    @atualizando ||= Set.new
  end

  def falhas
    @falhas ||= {}
  end

  def get_json(url)
    requisitar(URI(url)) { |uri| Net::HTTP::Get.new(uri) }
  end

  def post_json(url, corpo)
    requisitar(URI(url)) do |uri|
      req = Net::HTTP::Post.new(uri)
      req["Content-Type"] = "application/json"
      req.body = JSON.generate(corpo)
      req
    end
  end

  def requisitar(uri, verificar_ssl: true, tentativa: 1, &montar)
    esperar_intervalo(uri.host)

    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = uri.scheme == "https"
    http.verify_mode = verificar_ssl ? OpenSSL::SSL::VERIFY_PEER : OpenSSL::SSL::VERIFY_NONE
    http.open_timeout = TIMEOUT
    http.read_timeout = TIMEOUT

    req = montar.call(uri)
    req["Accept"] = "application/json"
    req["User-Agent"] = "HarvestPoint/1.0 (projeto academico)"

    resp = http.request(req)

    # 429 = "muitas requisições": espera um pouco e tenta de novo
    if resp.code == "429" && tentativa < TENTATIVAS
      espera = (resp["Retry-After"] || 11).to_f
      sleep([espera, 15].min)
      return requisitar(uri, verificar_ssl: verificar_ssl, tentativa: tentativa + 1, &montar)
    end
    raise Erro, mensagem_http(resp, uri) unless resp.is_a?(Net::HTTPSuccess)

    JSON.parse(resp.body)
  rescue OpenSSL::SSL::SSLError
    # Sem verificar o certificado só no Windows de desenvolvimento; em produção
    # isso abriria espaço para alguém no meio do caminho trocar os números.
    raise if !verificar_ssl || Rails.env.production?

    requisitar(uri, verificar_ssl: false, tentativa: tentativa, &montar)
  end

  def mensagem_http(resp, uri)
    if resp.code == "429"
      "limite de requisições da API atingido (HTTP 429). Aguarde cerca de 1 minuto e recarregue a tela"
    else
      "HTTP #{resp.code} em #{uri.host}"
    end
  end

  # Garante um intervalo mínimo entre chamadas ao mesmo site, mesmo com várias telas pedindo ao mesmo tempo
  def esperar_intervalo(host)
    intervalo = INTERVALOS.fetch(host, INTERVALO_PADRAO)
    TRAVA.synchronize do
      @ultimas_chamadas ||= {}
      if (ultima = @ultimas_chamadas[host])
        falta = intervalo - (Process.clock_gettime(Process::CLOCK_MONOTONIC) - ultima)
        sleep(falta) if falta.positive?
      end
      @ultimas_chamadas[host] = Process.clock_gettime(Process::CLOCK_MONOTONIC)
    end
  end

  def ler_cache(arquivo)
    return nil unless File.exist?(arquivo)

    JSON.parse(File.read(arquivo))
  rescue JSON::ParserError
    nil
  end
end
