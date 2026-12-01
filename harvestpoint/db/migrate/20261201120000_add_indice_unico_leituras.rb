# Uma leitura por sensor e horário: impede que um reenvio do dispositivo grave duas vezes.
# Troca o índice comum (sensor_id, data_hora) por um único. Conferido antes: não havia leitura repetida no banco.
class AddIndiceUnicoLeituras < ActiveRecord::Migration[8.1]
  def change
    remove_index :leitura_sensores, %i[sensor_id data_hora], name: "index_leitura_sensores_on_sensor_id_and_data_hora"
    add_index :leitura_sensores, %i[sensor_id data_hora], unique: true, name: "index_leituras_sensor_hora_unica"
  end
end
