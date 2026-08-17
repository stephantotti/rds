# RESOURCE: chave KMS dedicada para criptografar o storage do Aurora
# (criptografia "at-rest" — os dados gravados em disco).
#
# Poderiamos usar a chave gerenciada padrao da AWS (aws/rds), mas criar
# uma chave propria da o controle explicito sobre quem pode usa-la
# (policy propria) e permite rotacionar/revogar de forma independente
# de outros servicos que tambem usariam a chave padrao.
resource "aws_kms_key" "aurora" {
  description             = "Chave KMS para criptografia do cluster Aurora (${var.project_name})"
  deletion_window_in_days = 7
  enable_key_rotation     = true # rotaciona o material criptografico automaticamente a cada ano
}

resource "aws_kms_alias" "aurora" {
  name          = "alias/${var.project_name}-aurora"
  target_key_id = aws_kms_key.aurora.key_id
}
