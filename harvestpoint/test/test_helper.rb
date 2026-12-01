ENV["RAILS_ENV"] ||= "test"
require_relative "../config/environment"
require "rails/test_help"

module ActiveSupport
  class TestCase
    # Em série por padrão: com 50+ testes o Rails liga o paralelismo em threads, e no
    # Windows com Postgres a suíte travava (mensagens "arrived from server while idle").
    # Alguns testes também mudam ENV (DISPOSITIVO_CHAVE), o que não é seguro entre threads.
    # Para paralelizar numa máquina Linux/CI: PARALLEL_WORKERS=4 bin/rails test
    parallelize(workers: ENV.fetch("PARALLEL_WORKERS", 1).to_i, with: :threads)

    # Sem fixtures nesta entrega: os testes de API criam os registros que precisam.

    # Add more helper methods to be used by all tests here...
  end
end
