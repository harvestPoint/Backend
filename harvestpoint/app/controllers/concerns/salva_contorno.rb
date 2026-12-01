# PATCH .../contorno — grava (ou apaga, com contorno: null) o desenho do mapa.
# Só técnico desenha. Com atualizar_area: true a área cadastrada passa a ser a do desenho.
module SalvaContorno
  extend ActiveSupport::Concern

  private

  def salvar_contorno(registro, campo_area)
    corpo = request.request_parameters
    pontos = ComContorno.normalizar(corpo["contorno"])
    if pontos == :invalido
      return render json: { error: "invalid_data", message: "Contorno inválido",
                            fields: { contorno: ["Envie uma lista de pontos [latitude, longitude]"] } }, status: :unprocessable_content
    end

    registro.contorno = pontos
    registro[campo_area] = ComContorno.area_ha(pontos) if pontos && ActiveModel::Type::Boolean.new.cast(corpo["atualizar_area"])
    if registro.save
      render json: { data: registro.as_json_public, message: pontos ? "Contorno salvo" : "Contorno apagado" }, status: :ok
    else
      render_validation_errors(registro)
    end
  end
end
