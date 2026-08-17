# RESOURCE: Security Group da aplicacao — representa quem PODE conectar no
# banco (ex: seria o mesmo SG usado pelas tasks do ECS ou pela Lambda dos
# labs anteriores, anexado a elas). Criado aqui isolado, generico, so para
# o lab funcionar de forma independente.
resource "aws_security_group" "app" {
  name        = "${var.project_name}-app-sg"
  description = "SG generico representando uma aplicacao que precisa falar com o banco"
  vpc_id      = data.aws_vpc.default.id

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

# RESOURCE: Security Group do banco de dados. So aceita conexao na porta
# 5432 (PostgreSQL) vinda do SG da aplicacao — nunca da internet.
resource "aws_security_group" "db" {
  name        = "${var.project_name}-db-sg"
  description = "Permite conexao na porta do Postgres apenas de origens autorizadas"
  vpc_id      = data.aws_vpc.default.id

  ingress {
    description     = "Postgres a partir do SG da aplicacao"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [aws_security_group.app.id]
  }

  # Regra extra, opcional: libera CIDRs adicionais (ex: sua maquina via VPN,
  # ou um bastion host), caso voce queira conectar direto para estudar/testar
  dynamic "ingress" {
    for_each = length(var.allowed_cidr_blocks) > 0 ? [1] : []
    content {
      description = "Postgres a partir de CIDRs explicitamente autorizados (uso pontual/estudo)"
      from_port   = 5432
      to_port     = 5432
      protocol    = "tcp"
      cidr_blocks = var.allowed_cidr_blocks
    }
  }

  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}
