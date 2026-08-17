# O RDS Proxy resolve um problema classico com Lambda/apps serverless:
# cada invocacao pode abrir uma conexao NOVA com o banco, e sob carga alta
# isso esgota o "max_connections" do Postgres rapidamente. O Proxy fica
# entre a aplicacao e o banco, mantendo um POOL de conexoes já abertas e
# reaproveitando-as — a aplicacao conecta no Proxy, nao direto no cluster.

# RESOURCE: Role que o RDS Proxy assume para conseguir ler a senha master
# no Secrets Manager (a mesma senha gerenciada automaticamente pelo
# "manage_master_user_password" em aurora.tf)
resource "aws_iam_role" "rds_proxy" {
  name = "${var.project_name}-rds-proxy-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "rds.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy" "rds_proxy_secrets" {
  name = "${var.project_name}-rds-proxy-secrets-access"
  role = aws_iam_role.rds_proxy.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["secretsmanager:GetSecretValue"]
      Resource = [aws_rds_cluster.this.master_user_secret[0].secret_arn]
    }]
  })
}

# RESOURCE: o Proxy em si
resource "aws_db_proxy" "aurora" {
  name                   = "${var.project_name}-proxy"
  engine_family           = "POSTGRESQL"
  role_arn                = aws_iam_role.rds_proxy.arn
  vpc_subnet_ids           = data.aws_subnets.default.ids
  vpc_security_group_ids   = [aws_security_group.db.id]
  require_tls              = true # forca TLS tambem entre app -> proxy

  auth {
    auth_scheme = "SECRETS"
    iam_auth    = "DISABLED" # aqui usamos o secret da senha master; poderia usar IAM tambem
    secret_arn  = aws_rds_cluster.this.master_user_secret[0].secret_arn
  }
}

# RESOURCE: associa o Proxy ao cluster Aurora de fato — sem isso, o Proxy
# existiria mas nao saberia para qual banco encaminhar as conexoes
resource "aws_db_proxy_default_target_group" "aurora" {
  db_proxy_name = aws_db_proxy.aurora.name

  connection_pool_config {
    max_connections_percent      = 75 # % do max_connections do banco que o pool pode usar
    max_idle_connections_percent = 25
  }
}

resource "aws_db_proxy_target" "aurora" {
  db_proxy_name         = aws_db_proxy.aurora.name
  target_group_name      = aws_db_proxy_default_target_group.aurora.name
  db_cluster_identifier   = aws_rds_cluster.this.cluster_identifier
}
