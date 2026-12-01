# Leituras SIMULADAS para as contas de demonstração.
#
#   ruby bin/rails demo:atualizar_leituras
#
# Só mexe em sensores com código "HP-DEMO-..." ou "SIM-..." (simulados por definição). Sensores físicos
# (ex.: ESP32-01) nunca recebem leitura simulada. Preenche de hora em hora desde a última leitura até agora
# (no máximo 30 dias). A última leitura passa pelas regras normais (alertas e janela de colheita).
namespace :demo do
  desc "Preenche leituras simuladas de hora em hora até agora nos sensores HP-DEMO-* e SIM-*"
  task atualizar_leituras: :environment do
    # perfil do clima do lugar: [faixa de temperatura °C, faixa de umidade %] ao longo do dia
    perfis = {
      "Petrolina" => [[24.0, 34.0], [42, 66]],        # semiárido (Vale do São Francisco)
      "Glória do Goitá" => [[21.5, 31.0], [58, 90]]   # Zona da Mata de Pernambuco, mais úmida
    }
    padrao = perfis["Petrolina"]
    sensores = Sensor.where("codigo LIKE 'HP-DEMO-%' OR codigo LIKE 'SIM-%'").includes(lote: :propriedade)
    abort "nenhum sensor de demonstração (HP-DEMO-*/SIM-*) encontrado" if sensores.empty?

    agora = Time.current.beginning_of_hour
    sensores.each do |s|
      municipio = s.lote&.propriedade&.municipio.to_s
      (ft, fu) = perfis.find { |nome, _| municipio.include?(nome) }&.last || padrao
      rng = Random.new(s.id)
      ultima = s.leitura_sensores.maximum(:data_hora)
      inicio = [ultima ? ultima + 1.hour : agora - 14.days, agora - 30.days].max.beginning_of_hour
      horas = ((agora - inicio) / 3600).floor
      if horas.negative?
        puts "#{s.codigo}: já atualizado"
        next
      end

      linhas = (0..horas).map do |k|
        t = (inicio + k.hours).in_time_zone("America/Recife")
        h = t.hour + t.min / 60.0
        c = Math.sin(((h - 9) / 24.0) * 2 * Math::PI) # mais quente às 15 h, mais frio às 3 h
        onda = Math.sin(t.to_date.yday / 5.0)        # variação lenta entre os dias
        { temperatura: (ft[0] + (ft[1] - ft[0]) * (0.5 + 0.5 * c) + onda * 1.2 + rng.rand(-0.4..0.4)).round(1),
          umidade: (fu[1] - (fu[1] - fu[0]) * (0.5 + 0.5 * c) - onda * 3 + rng.rand(-1.5..1.5)).clamp(5, 100).round(1),
          data_hora: t.utc }
      end
      ultima_linha = linhas.pop
      if linhas.any?
        LeituraSensor.insert_all(linhas.map { |l| l.merge(sensor_id: s.id, created_at: Time.current, updated_at: Time.current) },
                                 unique_by: :index_leituras_sensor_hora_unica)
      end
      s.leitura_sensores.create!(ultima_linha) # esta passa pelas regras de alerta e colheita
      puts "#{s.codigo} (#{municipio}): +#{linhas.size + 1} leituras simuladas até #{ultima_linha[:data_hora].in_time_zone('America/Recife').strftime('%d/%m %H:%M')}"
    end
  end
end
