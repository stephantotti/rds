output "cluster_endpoint" {
  description = "Endpoint de ESCRITA (sempre aponta para o writer atual)"
  value       = aws_rds_cluster.this.endpoint
}

output "cluster_reader_endpoint" {
  description = "Endpoint de LEITURA (balanceia entre todas as readers)"
  value       = aws_rds_cluster.this.reader_endpoint
}

output "cluster_identifier" {
  value = aws_rds_cluster.this.cluster_identifier
}

output "cluster_resource_id" {
  description = "ID interno usado para montar ARNs de IAM Database Authentication"
  value       = aws_rds_cluster.this.cluster_resource_id
}

output "master_user_secret_arn" {
  description = "ARN do secret com a senha master, gerenciado automaticamente pela AWS"
  value       = aws_rds_cluster.this.master_user_secret[0].secret_arn
}

output "proxy_endpoint" {
  description = "Endpoint do RDS Proxy — use este em vez do endpoint direto quando vier de Lambda/ambientes com muitas conexoes concorrentes"
  value       = aws_db_proxy.aurora.endpoint
}

output "kms_key_arn" {
  value = aws_kms_key.aurora.arn
}
