# E-mail com o link de redefinição de senha.
class SenhaMailer < ApplicationMailer
  def redefinir(usuario, link)
    @nome = usuario.nome
    @link = link
    mail(to: usuario.email, subject: "HarvestPoint: crie uma nova senha")
  end
end
