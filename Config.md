# O que está implementado de verdade no lab de RDS/Aurora vs o que é só conceitual

Este documento existe para deixar claro, tópico por tópico, o que o `terraform apply` deste projeto **realmente cria** na AWS, e o que ficou apenas **documentado/explicado** no README (seja porque é uma ação pontual, seja porque não existe suporte nativo no Terraform para aquilo ainda).

---

## ✅ Implementado de verdade no Terraform (roda com `apply`)

| Tópico | Onde | O que realmente existe |
|---|---|---|
| Multi-AZ / base do failover | `aurora.tf` | Writer + readers criados de fato, em AZs diferentes |
| Criptografia at-rest | `kms.tf` + `aurora.tf` | Chave KMS real, `storage_encrypted = true` |
| Criptografia in-transit | `aurora.tf` | `rds.force_ssl = 1` no parameter group |
| Backup automático (base do PITR) | `aurora.tf` | `backup_retention_period = 7` configurado |
| Secrets Manager + rotação | `aurora.tf` | `manage_master_user_password = true` — secret e rotação de verdade |
| IAM Database Authentication (infra) | `aurora.tf` + `iam.tf` | `iam_database_authentication_enabled = true`, role e policy IAM criadas |
| RDS Proxy | `proxy.tf` | Proxy, target group e associação com o cluster, tudo real |
| Performance Insights | `aurora.tf` | `performance_insights_enabled = true` por instância |
| Enhanced Monitoring | `aurora.tf` + `iam.tf` | `monitoring_interval`, role dedicada, tudo real |
| Auto scaling de réplicas | `autoscaling.tf` | Target e policy reais, funcionaria de verdade sob carga |

Isso tudo, se você rodar `terraform apply`, **sobe de fato** na sua conta AWS.

---

## ⚠️ Parcialmente implementado — infra existe, mas falta um passo manual

- **IAM Database Authentication**: a permissão IAM está criada, mas o **usuário dentro do Postgres** (`CREATE USER app_iam_user WITH LOGIN; GRANT rds_iam...`) precisa ser criado via SQL manualmente — Terraform não gerencia usuários *dentro* do banco, só a infraestrutura ao redor. Sem esse passo, a autenticação IAM não funciona ainda.

---

## ❌ Só descrito/conceitual — não existe nenhum recurso Terraform

| Tópico | Situação real |
|---|---|
| **Point-in-Time Recovery** | O backup que permite o PITR está configurado, mas o *restore* em si é uma ação via `aws rds restore-db-cluster-to-point-in-time` — não é (e não faz sentido ser) um recurso Terraform, é uma operação pontual |
| **Snapshot manual** | Só o comando CLI, não há recurso Terraform criando snapshot |
| **Blue/Green Deployment** | Só CLI — não existe resource nativo no provider AWS do Terraform pra isso ainda |
| **Aurora Global Database (DR cross-region)** | Mencionado como conceito, nenhum código — deixado de fora por decisão de escopo (custo/complexidade) |
| **Migração via DMS** | 100% conceitual, nenhuma linha de Terraform ou comando prático |
| **Simulação de failover, teste de query lenta, teste de carga pro autoscaling** | São ações que você executaria *depois* da infra estar no ar — nenhuma delas é "criada", são testes/validações |
| **Custo (FinOps)** | Discussão pura, sem nenhum artefato técnico |

---

## Resumo honesto

Cerca de **10 dos 14 tópicos têm infraestrutura real implementada**. Os outros 4 (PITR restore, snapshot manual, Blue/Green, DMS, Global Database) são, por natureza, **ações operacionais ou features sem suporte nativo no Terraform ainda** — não dá pra "implementar" um restore de PITR como recurso permanente, por exemplo, porque ele cria um cluster novo sob demanda.

## Possíveis próximos passos para fechar lacunas

1. Adicionar o `aws_rds_global_cluster` de verdade (Aurora Global Database) — esse *tem* suporte no Terraform, ficou de fora só por decisão de escopo.
2. Automatizar a criação do usuário IAM via `null_resource` + `local-exec` rodando o SQL automaticamente (mesmo padrão usado no build da Lambda), fechando a lacuna do IAM Database Authentication.