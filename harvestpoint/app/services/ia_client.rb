require "net/http"
require "json"

# Cliente HTTP para comunicação entre o backend Rails e o microsserviço Python (Backend-IA).
# Configurações via variáveis de ambiente:
# - BACKEND_IA_URL (padrão: http://localhost:8000)
# - BACKEND_IA_TOKEN (opcional; enviado em X-Service-Token sem expor nos logs)
class IaClient
  class IndisponivelErro < StandardError; end

  OPEN_TIMEOUT = 5
  READ_TIMEOUT = 20

  def self.base_url
    ENV.fetch("BACKEND_IA_URL", "http://localhost:8000").sub(%r{/+\z}, "")
  end

  def self.service_token
    ENV["BACKEND_IA_TOKEN"].presence
  end

  def self.saude
    requisitar(:get, "/health")
  end

  def self.analise_completa(payload)
    requisitar(:post, "/api/v1/analise/completa", corpo: payload)
  end

  def self.demo_sintetico(filtros = {})
    query = filtros.compact.to_query
    caminho = query.present? ? "/api/v1/demo/sintetico?#{query}" : "/api/v1/demo/sintetico"
    requisitar(:get, caminho)
  end

  def self.requisitar(metodo, caminho, corpo: nil)
    uri = URI("#{base_url}#{caminho}")
    http = Net::HTTP.new(uri.host, uri.port)
    http.use_ssl = uri.scheme == "https"
    http.open_timeout = OPEN_TIMEOUT
    http.read_timeout = READ_TIMEOUT

    req = metodo == :post ? Net::HTTP::Post.new(uri) : Net::HTTP::Get.new(uri)
    req["Accept"] = "application/json"
    req["Content-Type"] = "application/json" if metodo == :post
    token = service_token
    req["X-Service-Token"] = token if token
    req.body = JSON.generate(corpo) if corpo

    resp = http.request(req)
    unless resp.is_a?(Net::HTTPSuccess)
      raise IndisponivelErro, "Serviço de IA respondeu HTTP #{resp.code}"
    end

    JSON.parse(resp.body)
  rescue JSON::ParserError
    raise IndisponivelErro, "Resposta inválida recebida do serviço de IA"
  rescue SocketError, SystemCallError, Timeout::Error, Net::OpenTimeout, Net::ReadTimeout, IOError, OpenSSL::SSL::SSLError => e
    Rails.logger.warn("[IaClient] falha ao consultar Backend-IA (#{e.class}): #{e.message}")
    raise IndisponivelErro, "Serviço de Data Science (Backend-IA) indisponível no momento"
  end
end
