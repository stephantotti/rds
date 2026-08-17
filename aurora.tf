# RESOURCE: DB Subnet Group — diz ao Aurora em quais subnets/AZs ele PODE
# colocar seus nodes. Precisa cobrir pelo menos 2 AZs diferentes; e essa
# distribuicao entre AZs que da a base para o Multi-AZ funcionar.
resource "aws_db_subnet_group" "aurora" {
  name       = "${var.project_name}-subnet-group"
  subnet_ids = data.aws_subnets.default.ids
}

# RESOURCE: Cluster Parameter Group — parametros aplicados a TODAS as
# instancias do cluster (writer + readers). Usamos aqui para forcar SSL/TLS
# em todas as conexoes (criptografia "in-transit"), complementando a
# criptografia "at-rest" que a chave KMS ja garante para os dados em disco.
resource "aws_rds_cluster_parameter_group" "aurora" {
  name        = "${var.project_name}-cluster-pg"
  family      = "aurora-postgresql15"
  description = "Parametros customizados do cluster Aurora (${var.project_name})"

  parameter {
    name         = "rds.force_ssl"
    value        = "1" # 1 = exige que toda conexao use SSL, senao e recusada
    apply_method = "pending-reboot"
  }
}

# RESOURCE: o CLUSTER Aurora em si — a camada de STORAGE compartilhado,
# replicado automaticamente entre AZs por baixo dos panos pela propria
# AWS (6 copias dos dados, distribuidas em 3 AZs, de forma transparente).
# O cluster NAO roda computo sozinho — para isso, precisamos de instancias
# (writer/readers), criadas logo abaixo.
resource "aws_rds_cluster" "this" {
  cluster_identifier = "${var.project_name}-cluster"
  engine              = var.engine
  engine_version       = var.engine_version
  database_name        = var.db_name
  master_username       = var.master_username

  # FEATURE: gerencia automaticamente a senha master no Secrets Manager,
  # incluindo ROTACAO AUTOMATICA nativa, sem voce precisar escrever nenhuma
  # Lambda de rotacao (diferente do secret "nosso" que criamos manualmente
  # nos labs de ECS/Lambda). E o jeito recomendado hoje em dia de lidar
  # com a senha master do RDS/Aurora.
  manage_master_user_password = true

  db_subnet_group_name            = aws_db_subnet_group.aurora.name
  vpc_security_group_ids          = [aws_security_group.db.id]
  db_cluster_parameter_group_name = aws_rds_cluster_parameter_group.aurora.name

  # CRIPTOGRAFIA AT-REST: dados gravados em disco sao criptografados com
  # a chave KMS dedicada que criamos em kms.tf
  storage_encrypted = true
  kms_key_id         = aws_kms_key.aurora.arn

  # BACKUP / POINT-IN-TIME RECOVERY: o Aurora tira snapshots continuos e
  # guarda os logs de transacao pelo periodo definido aqui — e essa janela
  # que voce pode "restaurar para qualquer segundo especifico" (PITR)
  backup_retention_period = var.backup_retention_days
  preferred_backup_window = "03:00-04:00" # horario de menor uso, em UTC

  # MAINTENANCE WINDOW: quando a AWS pode aplicar patches/upgrades menores
  # automaticos. Diferente do backup window, de propósito, para nao
  # coincidir os dois no mesmo horario
  preferred_maintenance_window = "mon:04:30-mon:05:30"

  # IAM DATABASE AUTHENTICATION: permite autenticar no banco usando tokens
  # IAM temporarios (via aws_iam_role.app_db_iam_auth em iam.tf), em vez de
  # usuario/senha fixos — elimina a necessidade de distribuir credenciais
  # de banco para aplicacoes que ja rodam com uma IAM Role
  iam_database_authentication_enabled = true

  # Exporta os logs do Postgres (incluindo log de queries lentas, se
  # configurado via parameter group) para o CloudWatch Logs
  enabled_cloudwatch_logs_exports = ["postgresql"]

  # Protege contra "terraform destroy"/"delete" acidental em ambientes
  # reais. Deixado "false" aqui de proposito, so porque e um LAB e
  # precisamos conseguir destruir no final — em producao, isso deveria
  # ser "true"
  deletion_protection = false

  # Ao destruir, pula a criacao de snapshot final — de novo, aceitavel
  # SO porque e lab. Em producao, normalmente se define skip_final_snapshot
  # = false e um final_snapshot_identifier, para nunca perder dados ao
  # apagar um cluster
  skip_final_snapshot = true
}

# RESOURCE: instancia WRITER — a unica instancia do cluster que aceita
# escrita. "identifier" com sufixo "-writer" so por clareza; o Aurora
# decide automaticamente qual instancia e o writer no momento da criacao
# (normalmente a primeira criada).
resource "aws_rds_cluster_instance" "writer" {
  identifier         = "${var.project_name}-writer"
  cluster_identifier = aws_rds_cluster.this.id
  instance_class      = var.instance_class
  engine               = aws_rds_cluster.this.engine
  engine_version        = aws_rds_cluster.this.engine_version

  # PERFORMANCE INSIGHTS: coleta detalhada de queries, wait events, tempo
  # de execucao — essencial para diagnosticar lentidao sem precisar de
  # ferramentas externas de APM
  performance_insights_enabled          = true
  performance_insights_kms_key_id       = aws_kms_key.aurora.arn
  performance_insights_retention_period = 7 # dias (7 = gratis; acima disso, tem custo)

  # ENHANCED MONITORING: metricas de SO coletadas a cada N segundos
  # (aqui, 60s) — CPU, memoria, disco, processos rodando dentro da propria
  # instancia, mais granular que o CloudWatch padrao
  monitoring_interval = 60
  monitoring_role_arn = aws_iam_role.rds_monitoring.arn
}

# RESOURCE: instancias READER — replicas de leitura, usando o MESMO storage
# compartilhado do cluster (por isso ficam consistentes quase instantaneamente,
# diferente de replicacao logica tradicional). "count" cria quantas
# definirmos em var.reader_count.
#
# Essas instancias sao a base do MULTI-AZ do Aurora: se o writer falhar,
# o Aurora promove automaticamente uma dessas readers para writer — SEM
# precisar copiar dados do zero, ja que o storage ja e compartilhado.
resource "aws_rds_cluster_instance" "reader" {
  count = var.reader_count

  identifier          = "${var.project_name}-reader-${count.index + 1}"
  cluster_identifier  = aws_rds_cluster.this.id
  instance_class       = var.instance_class
  engine                = aws_rds_cluster.this.engine
  engine_version         = aws_rds_cluster.this.engine_version

  performance_insights_enabled          = true
  performance_insights_kms_key_id       = aws_kms_key.aurora.arn
  performance_insights_retention_period = 7

  monitoring_interval = 60
  monitoring_role_arn = aws_iam_role.rds_monitoring.arn
}
