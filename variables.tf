# Regiao AWS onde tudo sera criado
variable "aws_region" {
  description = "Regiao AWS"
  type        = string
  default     = "us-east-1"
}

# Prefixo usado no nome de quase todo recurso
variable "project_name" {
  description = "Nome do projeto, usado como prefixo dos recursos"
  type        = string
  default     = "lab-aurora"
}

# Engine do Aurora. "aurora-postgresql" e o mais cobrado no mercado hoje,
# ao lado do "aurora-mysql"
variable "engine" {
  description = "Engine do Aurora"
  type        = string
  default     = "aurora-postgresql"
}

variable "engine_version" {
  description = "Versao do engine Aurora PostgreSQL"
  type        = string
  default     = "15.4"
}

# Classe de instancia dos nodes do cluster (writer e readers).
# db.t3/db.t4g sao classes "burstable", baratas, boas para lab/dev.
# Em producao com carga real, geralmente usa-se db.r6g/db.r7g (otimizadas
# para memoria) ou Aurora Serverless v2 para cargas variaveis.
variable "instance_class" {
  description = "Classe de instancia dos nodes do Aurora"
  type        = string
  default     = "db.t4g.medium"
}

variable "master_username" {
  description = "Usuario master do banco"
  type        = string
  default     = "labadmin"
}

variable "db_name" {
  description = "Nome do banco de dados inicial criado no cluster"
  type        = string
  default     = "labdb"
}

# Quantos dias o RDS mantem backups automaticos — usado para Point-in-Time Recovery
variable "backup_retention_days" {
  description = "Retencao de backups automaticos, em dias (habilita PITR dentro dessa janela)"
  type        = number
  default     = 7
}

# Quantidade de instancias "reader" (replicas) alem do writer.
# Cada reader e uma copia de leitura, usando o MESMO storage compartilhado
# do cluster Aurora (diferente de read replica tradicional do RDS classico)
variable "reader_count" {
  description = "Quantidade de instancias reader (replicas) no cluster Aurora"
  type        = number
  default     = 1
}

# Limites de auto scaling das reader instances
variable "min_reader_count" {
  description = "Minimo de readers quando o auto scaling reduzir"
  type        = number
  default     = 1
}

variable "max_reader_count" {
  description = "Maximo de readers quando o auto scaling aumentar"
  type        = number
  default     = 4
}

# CIDR de quem pode conectar na porta do banco (ex: seu bastion, sua VPN,
# ou o Security Group de uma aplicacao). Deixado generico neste lab.
variable "allowed_cidr_blocks" {
  description = "Blocos CIDR autorizados a conectar na porta do banco (alem do proprio SG de app)"
  type        = list(string)
  default     = []
}
