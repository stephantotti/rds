# RESOURCE: Role usada pelo RDS/Aurora para publicar metricas de "Enhanced
# Monitoring" no CloudWatch Logs (metricas de SO — CPU, memoria, I/O, processos
# — coletadas de dentro da propria instancia, no nivel de granularidade de
# segundos, diferente das metricas padrao do CloudWatch que sao por instancia
# a cada minuto).
resource "aws_iam_role" "rds_monitoring" {
  name = "${var.project_name}-rds-monitoring-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "monitoring.rds.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "rds_monitoring" {
  role       = aws_iam_role.rds_monitoring.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AmazonRDSEnhancedMonitoringRole"
}

# RESOURCE: Role de exemplo que representa "uma aplicacao" que vai se
# autenticar no banco usando IAM Database Authentication, em vez de usuario
# e senha tradicionais. Na pratica, essa seria a mesma Task Role do ECS ou
# a Execution Role da Lambda dos labs anteriores — criada aqui isolada
# para o lab funcionar sozinho.
resource "aws_iam_role" "app_db_iam_auth" {
  name = "${var.project_name}-app-iam-db-auth-role"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" } # troque pelo principal real (ecs-tasks, lambda, etc)
      Action    = "sts:AssumeRole"
    }]
  })
}

# Policy que autoriza essa role a "logar" no banco via IAM, mas SOMENTE
# como o usuario de banco especifico "app_iam_user" (criado manualmente
# dentro do Postgres — Terraform nao cria usuarios de banco, isso e feito
# via SQL, explicado no README). Repare que a permissao IAM so autoriza
# a CONEXAO; ela nao concede privilegios dentro do banco (SELECT, INSERT,
# etc) — esses continuam sendo controlados pelo proprio Postgres via GRANT.
resource "aws_iam_role_policy" "app_db_iam_auth" {
  name = "${var.project_name}-iam-db-auth-policy"
  role = aws_iam_role.app_db_iam_auth.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = ["rds-db:connect"]
      # Formato do ARN de um "usuario de banco" no contexto do IAM Auth:
      # arn:aws:rds-db:REGIAO:ACCOUNT:dbuser:RESOURCE-ID/nome-do-usuario
      Resource = [
        "arn:aws:rds-db:${data.aws_region.current.name}:${data.aws_caller_identity.current.account_id}:dbuser:${aws_rds_cluster.this.cluster_resource_id}/app_iam_user"
      ]
    }]
  })
}
