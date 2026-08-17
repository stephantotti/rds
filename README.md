# Lab: RDS Aurora — infraestrutura + operação (Multi-AZ, backup, segurança, performance, escalabilidade)

Este lab vai além de "subir um banco com Terraform". Depois da infraestrutura, ele cobre — com comandos práticos, explicados linha a linha — os tópicos que costumam separar quem sabe *provisionar* de quem sabe *operar* um banco em produção: failover, Point-in-Time Recovery, IAM Database Authentication, RDS Proxy, Performance Insights, Enhanced Monitoring, auto scaling de réplicas e Blue/Green Deployments.

---

## Glossário de siglas usadas neste documento

| Sigla | Significado | O que é, resumidamente |
|---|---|---|
| **RDS** | Relational Database Service | Serviço da AWS de banco relacional gerenciado (várias engines: MySQL, PostgreSQL, Oracle, SQL Server, MariaDB) |
| **Aurora** | (nome próprio, não é sigla) | Engine de banco da AWS compatível com MySQL/PostgreSQL, com storage distribuído e replicado automaticamente |
| **AZ** | Availability Zone | Uma "sub-região" fisicamente isolada dentro de uma região AWS (datacenter próprio, energia própria) — espalhar recursos em várias AZs é a base da alta disponibilidade |
| **VPC** | Virtual Private Cloud | A rede privada isolada dentro da AWS onde seus recursos vivem |
| **CIDR** | Classless Inter-Domain Routing | A notação usada para descrever uma faixa de endereços IP (ex: `10.0.0.0/16`) |
| **KMS** | Key Management Service | Serviço da AWS para criar e gerenciar chaves de criptografia |
| **IAM** | Identity and Access Management | Serviço de identidade e permissões da AWS (quem pode fazer o quê) |
| **PITR** | Point-in-Time Recovery | Capacidade de restaurar um banco para um instante exato no passado (não só para o horário de um snapshot) |
| **TLS / SSL** | Transport Layer Security / Secure Sockets Layer | Protocolos que criptografam a comunicação em trânsito entre cliente e servidor (SSL é o nome antigo, TLS é o atual, mas os termos ainda são usados de forma intercambiável) |
| **DR** | Disaster Recovery | Estratégia e conjunto de práticas para recuperar sistemas após um desastre (queda de região inteira, por exemplo) |
| **RTO** | Recovery Time Objective | Quanto tempo, no máximo, o sistema pode ficar fora do ar até ser restaurado |
| **RPO** | Recovery Point Objective | Quantos dados, no máximo, a empresa aceita perder (medido em tempo — ex: "no máximo 5 minutos de dados perdidos") |
| **DMS** | Database Migration Service | Serviço da AWS para migrar bancos de dados de uma origem para um destino, com pouco downtime |
| **SCT** | Schema Conversion Tool | Ferramenta da AWS que converte a estrutura (schema) de um banco de uma engine para outra (ex: Oracle → PostgreSQL) |
| **CDC** | Change Data Capture | Técnica de capturar e replicar continuamente apenas as mudanças (inserts/updates/deletes) feitas num banco, em tempo real |
| **APM** | Application Performance Monitoring | Categoria de ferramentas focadas em monitorar performance de aplicações (ex: Datadog, New Relic) |
| **ACU** | Aurora Capacity Unit | Unidade de capacidade de computação/memória usada para medir e cobrar o Aurora Serverless v2 |
| **SO** | Sistema Operacional | — |

---

## RDS vs Aurora — a diferença que mais cai em entrevista

**RDS** é o serviço "genérico" de banco gerenciado da AWS — suporta várias engines. Numa configuração Multi-AZ tradicional do RDS, existe uma **réplica física síncrona** em outra AZ, funcionando como "standby" — em caso de falha, a AWS promove esse standby, o que envolve trocar o DNS do endpoint e geralmente leva de 60 a 120+ segundos.

**Aurora** não é "RDS com storage melhor" — é uma reengenharia da camada de armazenamento. O storage do Aurora é **distribuído automaticamente em 6 cópias, espalhadas em 3 AZs**, de forma transparente, desacoplado do compute. Isso muda tudo:

- Cada instância (writer ou reader) do cluster **compartilha o mesmo storage** — uma reader não é uma cópia separada dos dados, é outro "compute" acessando o mesmo storage distribuído.
- Failover é muito mais rápido (tipicamente segundos), porque promover uma reader a writer não exige copiar dados — o storage já é o mesmo.
- Aurora só suporta MySQL e PostgreSQL "compatible" — não existe Aurora Oracle ou Aurora SQL Server.

Este lab usa **Aurora PostgreSQL**, porque ele ilustra melhor os conceitos de Multi-AZ, replicação e failover que mais aparecem em entrevista.

---

## Arquitetura provisionada

```
                         VPC default
        ┌─────────────────────────────────────────────┐
        │                                                │
        │   Security Group (app) ──────┐                 │
        │                                │                │
        │                                ▼                │
        │   Security Group (db) ◄── porta 5432            │
        │        │                                        │
        │        ▼                                        │
        │   RDS Proxy (pool de conexoes)                  │
        │        │                                        │
        │        ▼                                        │
        │   ┌─────────────────────────────┐               │
        │   │   Cluster Aurora PostgreSQL   │               │
        │   │                                │               │
        │   │   Storage distribuido          │               │
        │   │   (6 copias, 3 AZs, automatico) │              │
        │   │                                │               │
        │   │   ┌────────┐  ┌────────┐       │               │
        │   │   │ Writer │  │ Reader │  ...  │               │
        │   │   └────────┘  └────────┘       │               │
        │   └─────────────────────────────┘               │
        │                                                │
        └─────────────────────────────────────────────┘

   Criptografia at-rest: chave KMS dedicada
   Criptografia in-transit: forcada via parameter group (rds.force_ssl)
   Backup automatico + PITR: janela de retencao configuravel
   IAM Database Authentication: habilitado no cluster
   Performance Insights + Enhanced Monitoring: habilitados por instancia
   Auto Scaling: ajusta quantidade de readers conforme CPU
```

---

## Estrutura de arquivos

```
lab-rds-aurora/
├── README.md
├── providers.tf
├── variables.tf
├── data.tf
├── kms.tf
├── security-group.tf
├── iam.tf
├── aurora.tf
├── proxy.tf
├── autoscaling.tf
└── outputs.tf
```
## O que cada arquivo faz e por que ele existe

### `providers.tf`
Declara qual provider o projeto usa (`hashicorp/aws`) e em qual versão (`~> 5.0`), além da versão mínima exigida do próprio Terraform. Sem esse arquivo, o Terraform não sabe que tipos de recurso existem (`aws_rds_cluster`, `aws_kms_key`, etc) nem como se autenticar na AWS. Travar a versão do provider evita que uma atualização automática introduza mudanças que quebrem o projeto no futuro.

### `variables.tf`
Centraliza todos os valores parametrizáveis do lab: região, nome do projeto (usado como prefixo em quase todo recurso), engine e versão do Aurora, classe de instância, nome de usuário/banco, dias de retenção de backup, quantidade de réplicas (mínima/máxima) e CIDRs extras autorizados a conectar no banco. Sem variáveis, qualquer mudança (por exemplo, trocar de PostgreSQL 15 para 16, ou aumentar o número de réplicas) exigiria caçar e editar valores espalhados por vários arquivos.

### `data.tf`
Não cria nada — apenas **consulta** informações que já existem na conta AWS: a VPC default, as subnets dessa VPC, o account ID atual e a região atual. É usado para descobrir onde criar os recursos (o Aurora precisa de subnets em pelo menos 2 AZs diferentes para existir) sem precisar hardcodar IDs, que mudam de conta para conta.

### `kms.tf`
Cria a chave de criptografia (KMS) usada para proteger os dados do Aurora **em repouso** (os dados gravados fisicamente em disco). Sem uma chave própria, teríamos que usar a chave gerenciada padrão da AWS (`aws/rds`), compartilhada com outros serviços da conta — ter uma chave dedicada dá controle explícito sobre quem pode usá-la e permite revogar/rotacionar de forma independente.

### `security-group.tf`
Define o "firewall" do banco: cria um Security Group genérico representando uma aplicação (`app`), e o Security Group do próprio banco (`db`), que só aceita conexões na porta 5432 vindas do SG da aplicação — nunca diretamente da internet. Essa camada é o que impede qualquer origem não autorizada de sequer tentar conectar no banco, antes mesmo de qualquer autenticação.

### `iam.tf`
Cria duas coisas distintas: (1) a role que o RDS/Aurora usa internamente para publicar métricas de Enhanced Monitoring no CloudWatch, e (2) uma role de exemplo representando "uma aplicação", com uma policy que autoriza especificamente o uso de IAM Database Authentication (permissão `rds-db:connect`), restrita a um usuário de banco específico. Sem essas roles, nem o monitoramento avançado nem a autenticação via IAM funcionariam, mesmo com o restante da infraestrutura no ar.

### `aurora.tf`
O arquivo central do lab. Cria o DB Subnet Group (onde o cluster pode colocar seus nodes, precisa cobrir múltiplas AZs), o Cluster Parameter Group (usado para forçar SSL em todas as conexões), o cluster Aurora propriamente dito (com criptografia, backup automático, IAM Database Authentication e senha master gerenciada automaticamente no Secrets Manager) e as instâncias de computação — uma writer e N readers, cada uma com Performance Insights e Enhanced Monitoring habilitados. É aqui que a maior parte dos tópicos de alta disponibilidade, segurança e observabilidade se conecta.

### `proxy.tf`
Cria o RDS Proxy — um intermediário que mantém um pool de conexões já abertas entre a aplicação e o banco, evitando que cada requisição (especialmente vindas de Lambda) precise abrir uma conexão nova, o que esgotaria rapidamente o limite de conexões do Postgres sob carga alta. Inclui a role IAM que o Proxy usa para ler a senha master no Secrets Manager, e a associação entre o Proxy e o cluster de fato.

### `autoscaling.tf`
Configura o Application Auto Scaling para ajustar automaticamente a quantidade de instâncias reader do cluster, entre um mínimo e um máximo, com base na CPU média das réplicas existentes. Sem esse arquivo, a quantidade de réplicas ficaria fixa no valor definido manualmente em `variables.tf`, exigindo intervenção humana para escalar em picos de leitura.

### `outputs.tf`
Expõe, depois do `terraform apply`, os valores que você precisa para efetivamente usar o banco: o endpoint de escrita, o endpoint de leitura, o identificador do cluster, o ARN do secret com a senha master, o endpoint do RDS Proxy e o ARN da chave KMS. Sem outputs, seria preciso ir manualmente no Console AWS ou rodar `aws rds describe-db-clusters` para descobrir esses valores toda vez.


---

## Passo 1 — Subir a infraestrutura

```bash
terraform init
terraform plan
terraform apply
```

**O que cada comando faz:**
- **`terraform init`** — baixa o provider da AWS (declarado em `providers.tf`) e inicializa o diretório de trabalho do Terraform. Precisa ser rodado sempre que você clona/baixa um projeto Terraform pela primeira vez, ou muda de provider/versão.
- **`terraform plan`** — calcula e mostra, sem aplicar nada, quais recursos seriam criados/alterados/destruídos. É a etapa de revisão antes de comprometer qualquer coisa na AWS.
- **`terraform apply`** — efetivamente cria os recursos na AWS, pedindo confirmação (`yes`) antes de prosseguir.

Isso cria: chave KMS, Security Groups, DB Subnet Group, Cluster Parameter Group, o cluster Aurora, uma instância writer, `reader_count` instâncias reader (padrão: 1), o RDS Proxy, e o Application Auto Scaling das réplicas.

**Sobre a senha master**: usamos `manage_master_user_password = true` no `aws_rds_cluster`, então você **nunca definiu uma senha manualmente** — a própria AWS gerou uma, guardou no Secrets Manager, e habilitou rotação automática nativa (diferente da rotação "manual" que fizemos nos labs de ECS/Lambda, aqui não precisa de nenhuma Lambda customizada). Para pegar a senha (só pra uso pontual de estudo — em produção sua aplicação nunca deveria ler isso manualmente):

```bash
aws secretsmanager get-secret-value \
  --secret-id $(terraform output -raw master_user_secret_arn) \
  --query SecretString --output text | jq
```

**O que esse comando faz:**
- **`aws secretsmanager get-secret-value`** — busca o valor armazenado de um secret no Secrets Manager
- **`--secret-id $(terraform output -raw master_user_secret_arn)`** — usa o `$(...)` do bash para executar o comando `terraform output -raw master_user_secret_arn` (que imprime só o ARN do secret, sem aspas nem formatação extra, graças ao `-raw`) e passar esse valor como argumento
- **`--query SecretString`** — filtra a resposta (que vem em JSON) para mostrar só o campo `SecretString`, que contém a senha (e outros metadados, como usuário e host) em formato de texto
- **`--output text`** — formata a saída como texto puro, em vez do JSON padrão da AWS CLI
- **`| jq`** — envia (pipe) essa saída para o `jq`, uma ferramenta que formata JSON de forma legível, já que o `SecretString` em si é um JSON dentro do JSON de resposta

---

## Tópico 1 — Alta disponibilidade e failover

**O que este tópico aborda:** o que acontece quando a instância que está recebendo escritas (o writer) falha — seja por problema de hardware, manutenção, ou qualquer outro motivo — e como o Aurora garante que o banco continue disponível sem intervenção manual.

O cluster já sobe com 1 writer + réplicas (`reader_count`, padrão 1) em AZs diferentes (o Terraform escolhe automaticamente subnets em AZs distintas dentro do DB Subnet Group). Isso já é Multi-AZ por natureza no Aurora — diferente do RDS clássico, não existe uma flag `multi_az = true` separada: **toda reader já é, por definição, uma instância pronta para assumir o papel de writer em outra AZ**.

### Simular um failover manualmente

```bash
aws rds failover-db-cluster \
  --db-cluster-identifier $(terraform output -raw cluster_identifier)
```

**O que esse comando faz:**
- **`aws rds failover-db-cluster`** — comando que força manualmente um failover num cluster Aurora, promovendo uma reader existente a writer e rebaixando o writer atual a reader — simulando o que aconteceria automaticamente numa falha real
- **`--db-cluster-identifier $(terraform output -raw cluster_identifier)`** — identifica qual cluster deve sofrer o failover, pegando o nome direto do output do Terraform (evitando digitar o nome manualmente)

Enquanto isso acontece, monitore:

```bash
watch -n 2 "aws rds describe-db-clusters \
  --db-cluster-identifier $(terraform output -raw cluster_identifier) \
  --query 'DBClusters[0].DBClusterMembers[*].[DBInstanceIdentifier,IsClusterWriter]' \
  --output table"
```

**O que esse comando faz:**
- **`watch -n 2 "..."`** — reexecuta o comando entre aspas a cada 2 segundos, atualizando a tela — útil pra observar mudanças em tempo real sem ficar rodando o comando manualmente
- **`aws rds describe-db-clusters`** — retorna informações detalhadas sobre um cluster RDS/Aurora
- **`--query 'DBClusters[0].DBClusterMembers[*].[DBInstanceIdentifier,IsClusterWriter]'`** — filtra a resposta JSON, pegando só a lista de instâncias-membro do cluster e, de cada uma, o nome e um booleano dizendo se ela é a writer atual
- **`--output table`** — formata como tabela, mais fácil de ler que JSON bruto

Você deve ver qual instância é `True` (writer) mudar de uma pra outra em poucos segundos — essa velocidade é justamente o diferencial do Aurora sobre o RDS tradicional.

**Ponto importante para entrevista**: sua aplicação não deveria estar hardcoded para conectar num IP ou instância específica — ela deve sempre usar o `cluster_endpoint` (endpoint de escrita) e `cluster_reader_endpoint` (endpoint de leitura), que são DNS que a AWS redireciona automaticamente para o writer/readers atuais, mesmo depois de um failover.

---

## Tópico 2 — Backup, snapshot e disaster recovery

**O que este tópico aborda:** como recuperar dados perdidos ou corrompidos — seja voltando pra um momento exato no tempo (PITR), seja restaurando um snapshot específico, seja se preparando para a perda de uma região inteira (DR).

### Backup automático e Point-in-Time Recovery (PITR)

Já configurado via `backup_retention_period = 7` em `aurora.tf` — isso mantém 7 dias de backups contínuos, permitindo restaurar para **qualquer segundo específico** dentro dessa janela, não só para o horário de um snapshot.

Restaurar para um ponto no tempo (isso sempre cria um **cluster novo**, nunca sobrescreve o original):

```bash
aws rds restore-db-cluster-to-point-in-time \
  --source-db-cluster-identifier $(terraform output -raw cluster_identifier) \
  --db-cluster-identifier lab-aurora-restaurado \
  --restore-type copy-on-write \
  --use-latest-restorable-time
```

**O que esse comando faz, flag por flag:**
- **`aws rds restore-db-cluster-to-point-in-time`** — cria um cluster novo, com os dados exatamente como estavam em um instante específico do passado
- **`--source-db-cluster-identifier`** — de qual cluster original os dados serão restaurados
- **`--db-cluster-identifier lab-aurora-restaurado`** — o nome do cluster **novo** que será criado com os dados restaurados
- **`--restore-type copy-on-write`** — cria o cluster restaurado compartilhando dados não alterados com o original (mais rápido e mais barato que uma cópia completa) — só grava dados novos onde houve diferença
- **`--use-latest-restorable-time`** — usa o ponto mais recente possível de restauração (a alternativa seria `--restore-to-time` com uma data/hora específica)

> Depois de restaurar, você ainda precisa criar instâncias (`aws_rds_cluster_instance`) apontando pro cluster restaurado — o comando acima só recria o storage/cluster, não o compute.

### Snapshot manual

```bash
aws rds create-db-cluster-snapshot \
  --db-cluster-identifier $(terraform output -raw cluster_identifier) \
  --db-cluster-snapshot-identifier lab-aurora-snapshot-manual
```

**O que esse comando faz:**
- **`aws rds create-db-cluster-snapshot`** — tira uma "foto" do estado atual do cluster, guardada indefinidamente até você apagar
- **`--db-cluster-identifier`** — qual cluster snapshotar
- **`--db-cluster-snapshot-identifier`** — o nome que você dá a esse snapshot específico, usado depois para restaurá-lo

Diferente do backup automático (que expira depois de `backup_retention_days`), um snapshot manual **fica retido indefinidamente** até você apagar explicitamente — útil antes de uma migração arriscada ou antes de um upgrade de versão major.

### Disaster Recovery cross-region (conceito)

Para DR entre regiões, o Aurora oferece o **Aurora Global Database** — réplicas com baixa latência (tipicamente sub-segundo) em outra região, promovíveis em caso de desastre regional inteiro. Não incluído neste lab por custo/complexidade, mas o recurso Terraform seria `aws_rds_global_cluster`, unindo múltiplos `aws_rds_cluster` (um por região) sob um único cluster global.

---

## Tópico 3 — Segurança

**O que este tópico aborda:** como proteger os dados tanto "parados" (gravados em disco) quanto "em movimento" (trafegando entre cliente e banco), e como controlar quem consegue se conectar — sem depender só de usuário e senha fixos.

### Criptografia at-rest e in-transit

Já configurado: `storage_encrypted = true` + `kms_key_id` (at-rest, `aurora.tf`) e `rds.force_ssl = 1` no Cluster Parameter Group (in-transit, `aurora.tf`).

- **At-rest** significa que os dados gravados fisicamente em disco estão criptografados — mesmo que alguém tivesse acesso físico ao armazenamento subjacente, os dados seriam ilegíveis sem a chave KMS.
- **In-transit** significa que a comunicação entre o cliente (sua aplicação) e o banco é criptografada via TLS/SSL — protegendo contra alguém "escutando" o tráfego de rede no meio do caminho.

Confirme que uma conexão sem SSL é recusada — tentando conectar sem forçar SSL deve dar erro, algo como `FATAL: pg_hba.conf entry ... no encryption`.

### IAM Database Authentication

Em vez de senha, a aplicação usa um **token temporário gerado via IAM** (válido por 15 minutos), assumindo a role `app_db_iam_auth` criada em `iam.tf`. A vantagem: não existe uma senha fixa pra vazar ou rotacionar manualmente — o acesso depende inteiramente das permissões IAM da aplicação, que já são controladas centralmente.

**Passo 1** — dentro do banco, crie um usuário PostgreSQL que aceita autenticação via IAM (isso é feito via SQL, o Terraform não gerencia usuários dentro do banco):

```sql
CREATE USER app_iam_user WITH LOGIN;
GRANT rds_iam TO app_iam_user;
```

**O que esse SQL faz:**
- **`CREATE USER app_iam_user WITH LOGIN`** — cria um usuário novo dentro do Postgres, capaz de se conectar (`LOGIN`)
- **`GRANT rds_iam TO app_iam_user`** — concede a esse usuário a role especial `rds_iam`, que o Aurora reconhece como "este usuário pode se autenticar via token IAM, em vez de senha tradicional"

**Passo 2** — gerar um token de autenticação e conectar (simulando o que a aplicação faria, usando as credenciais da role IAM):

```bash
TOKEN=$(aws rds generate-db-auth-token \
  --hostname $(terraform output -raw cluster_endpoint) \
  --port 5432 \
  --username app_iam_user)

PGPASSWORD="$TOKEN" psql \
  "host=$(terraform output -raw cluster_endpoint) port=5432 dbname=$(terraform output -raw cluster_identifier) user=app_iam_user sslmode=require"
```

**O que cada comando faz:**
- **`aws rds generate-db-auth-token`** — gera um token temporário (válido por 15 minutos) que funciona como senha, assinado usando as credenciais AWS atuais (as da role/usuário que está rodando o comando)
- **`--hostname`** / **`--port`** / **`--username`** — identificam pra qual banco, porta e usuário esse token está sendo gerado (o token é específico pra essa combinação)
- **`TOKEN=$(...)`** — guarda o token gerado numa variável de shell chamada `TOKEN`
- **`PGPASSWORD="$TOKEN" psql "..."`** — a variável de ambiente `PGPASSWORD` é lida automaticamente pelo `psql` (cliente de linha de comando do Postgres) como se fosse a senha — aqui, usamos o token IAM no lugar de uma senha de verdade
- **`sslmode=require`** — força a conexão a usar SSL, obrigatório porque o Aurora recusa autenticação IAM sem criptografia

**Ponto importante para entrevista**: a permissão IAM (`rds-db:connect`) só autoriza a **conexão** — os privilégios reais dentro do banco (o que esse usuário pode fazer, quais tabelas pode ler/escrever) continuam sendo controlados por `GRANT`/`REVOKE` dentro do próprio Postgres. São duas camadas de controle de acesso independentes: uma decide "você pode entrar", a outra decide "o que você pode fazer lá dentro".

### RDS Proxy

**O que é**: um intermediário que fica entre a aplicação e o banco, mantendo um conjunto ("pool") de conexões já abertas e reaproveitando-as entre requisições, em vez de cada requisição abrir/fechar sua própria conexão com o banco.

Já provisionado em `proxy.tf`. Use o `proxy_endpoint` (em vez do `cluster_endpoint`) quando a origem das conexões for algo com muitas invocações concorrentes e de vida curta — como uma função Lambda, exatamente como a que fizemos no lab anterior:

```bash
psql "host=$(terraform output -raw proxy_endpoint) port=5432 dbname=$(terraform output -raw cluster_identifier) sslmode=require"
```

**O que esse comando faz:** conecta via `psql` não diretamente no cluster, mas no endpoint do RDS Proxy — a conexão de fato com o banco é gerenciada pelo Proxy, que decide se reaproveita uma conexão já existente no pool ou abre uma nova.

Sem o Proxy, cada invocação de Lambda tende a abrir uma conexão nova com o banco — sob carga alta (centenas de invocações concorrentes), isso esgota rapidamente o `max_connections` do Postgres. O Proxy mantém um pool já aberto e reaproveita conexões entre invocações.

---

## Tópico 4 — Performance e monitoramento

**O que este tópico aborda:** como identificar e diagnosticar lentidão no banco — seja por queries mal escritas, falta de índices, ou realmente falta de recursos (CPU/memória) — antes de simplesmente "aumentar a instância" sem entender a causa raiz.

### Performance Insights

**O que é**: uma ferramenta de monitoramento que mostra, de forma visual, quais queries estão consumindo mais tempo de banco, e por quê (esperando I/O? esperando lock? realmente processando?).

Já habilitado nas instâncias (`aurora.tf`). Consultar as queries que mais consomem tempo/recursos:

```bash
aws pi get-resource-metrics \
  --service-type RDS \
  --identifier $(terraform output -raw cluster_identifier) \
  --metric-queries '[{"Metric":"db.load.avg"}]' \
  --start-time $(date -u -d '-1 hour' +%Y-%m-%dT%H:%M:%SZ) \
  --end-time $(date -u +%Y-%m-%dT%H:%M:%SZ)
```

**O que esse comando faz, flag por flag:**
- **`aws pi get-resource-metrics`** — `pi` é o sub-comando da AWS CLI para "Performance Insights"; esse comando busca métricas coletadas
- **`--service-type RDS`** — diz que o recurso monitorado é um banco RDS/Aurora (existem outros tipos de serviço suportados pelo Performance Insights)
- **`--identifier`** — identifica qual instância consultar
- **`--metric-queries '[{"Metric":"db.load.avg"}]'`** — especifica qual métrica buscar; `db.load.avg` é a métrica central do Performance Insights, representando a "carga média" do banco (quantas sessões ativas, em média, no período)
- **`--start-time` / `--end-time`** — o intervalo de tempo da consulta; aqui usamos `date -u -d '-1 hour'` para calcular "1 hora atrás" automaticamente, formatado no padrão ISO 8601 que a AWS espera

Na prática, é muito mais visual olhar isso pelo Console AWS (RDS → sua instância → aba Performance Insights) — o gráfico de "Database Load" mostra visualmente quais queries/waits estão consumindo mais tempo.

### Enhanced Monitoring

**O que é**: diferente do CloudWatch padrão (que coleta métricas da instância a cada 1 minuto, olhando "de fora"), o Enhanced Monitoring coleta métricas do sistema operacional **de dentro** da própria instância, com granularidade de até 1 segundo — CPU, memória, disco, e até a lista de processos rodando.

Já habilitado (`monitoring_interval = 60`, `aurora.tf`). Ver as métricas de sistema operacional diretamente:

```bash
aws logs tail RDSOSMetrics --follow
```

**O que esse comando faz:**
- **`aws logs tail`** — busca e exibe entradas de um log group do CloudWatch Logs
- **`RDSOSMetrics`** — o nome do log group padrão onde o RDS/Aurora publica as métricas de Enhanced Monitoring
- **`--follow`** — mantém o comando rodando, mostrando novas entradas de log em tempo real conforme chegam (parecido com `tail -f` no Linux)

### Diagnosticando lentidão: instância subdimensionada vs query mal otimizada

Esse é um ponto que costuma ser perguntado de forma conceitual: antes de simplesmente aumentar a `instance_class` (escala vertical), use o Performance Insights para checar se o gargalo é:

- **CPU/memória saturada de forma constante e ampla** → geralmente instância subdimensionada, escalar verticalmente ajuda
- **Poucas queries específicas dominando o "load"** → geralmente falta de índice ou query mal escrita — aumentar a instância só mascara o problema, não resolve

---

## Tópico 5 — Escalabilidade

**O que este tópico aborda:** como o banco cresce (ou encolhe) para acompanhar variações de carga — tanto de forma manual (trocando o tamanho da instância) quanto automática (adicionando/removendo réplicas de leitura sozinho).

### Auto scaling de read replicas

Já configurado em `autoscaling.tf`, mantendo a CPU média das readers em torno de 60%, entre `min_reader_count` e `max_reader_count`. Diferente do auto scaling do ECS (que ajusta quantidade de *tasks*), aqui o Aurora ajusta a quantidade de instâncias *reader* — o writer nunca escala horizontalmente (só verticalmente, trocando a `instance_class`), mas os readers sim, pois cada um é uma cópia independente de computo sobre o mesmo storage compartilhado.

Gerar carga artificial de leitura nas réplicas é a forma prática de ver isso funcionando (fora do escopo deste lab simples, mas ferramentas como `pgbench` servem bem para isso).

Verificar o estado atual do auto scaling:

```bash
aws application-autoscaling describe-scaling-activities \
  --service-namespace rds \
  --resource-id "cluster:$(terraform output -raw cluster_identifier)"
```

**O que esse comando faz:**
- **`aws application-autoscaling describe-scaling-activities`** — lista o histórico de ações de auto scaling (quando escalou, por qual motivo, de quanto pra quanto)
- **`--service-namespace rds`** — filtra pelo namespace de serviço "RDS" dentro do Application Auto Scaling (o mesmo serviço genérico de auto scaling usado por ECS, DynamoDB, etc — cada um usa um namespace diferente)
- **`--resource-id "cluster:..."`** — identifica exatamente qual recurso (nesse caso, qual cluster) consultar

### Aurora Serverless v2 (alternativa não usada neste lab)

Para cargas muito imprevisíveis (ex: ambiente de dev que fica ocioso boa parte do tempo), existe o modo Serverless v2, que escala a capacidade (medida em ACUs — Aurora Capacity Units) automaticamente, inclusive podendo chegar perto de zero. Trocaria, no `aws_rds_cluster`, o uso de `instance_class` fixo por um bloco `serverlessv2_scaling_configuration { min_capacity = 0.5, max_capacity = 4 }`, e as instâncias usariam `instance_class = "db.serverless"`. Não usamos aqui porque o objetivo do lab era ilustrar Multi-AZ com instâncias provisionadas de forma explícita.

---

## Tópico 6 — Manutenção e ciclo de vida

**O que este tópico aborda:** como o banco é atualizado (patches de segurança, novas versões da engine) ao longo do tempo, e como testar essas atualizações com segurança antes de aplicá-las de vez.

### Minor vs major version upgrade

Upgrades de versão **minor** (ex: PostgreSQL 15.4 → 15.5) geralmente são aplicados automaticamente dentro da `preferred_maintenance_window` definida em `aurora.tf`, sem quebrar compatibilidade — normalmente são correções de bugs e patches de segurança. Upgrades **major** (ex: PostgreSQL 15 → 16) exigem ação explícita — mudando `engine_version` no Terraform — e podem envolver mudanças de comportamento que quebram a aplicação, por isso nunca são automáticos.

### Blue/Green Deployments

**O que é**: uma técnica onde você cria um ambiente espelho ("green") sincronizado em tempo real com o ambiente atual ("blue"), testa mudanças (como um upgrade de versão) nesse espelho, e só troca o tráfego de produção para ele depois de validar que está tudo certo — com rollback simples caso algo dê errado.

Recurso relativamente novo do RDS/Aurora, ainda sem resource nativo no provider Terraform da AWS no momento — feito via CLI/Console.

```bash
aws rds create-blue-green-deployment \
  --blue-green-deployment-name lab-aurora-bluegreen \
  --source $(aws rds describe-db-clusters --db-cluster-identifier $(terraform output -raw cluster_identifier) --query 'DBClusters[0].DBClusterArn' --output text) \
  --target-engine-version 16.1 \
  --target-db-cluster-parameter-group-name default.aurora-postgresql16
```

**O que esse comando faz, flag por flag:**
- **`aws rds create-blue-green-deployment`** — cria o ambiente espelhado ("green"), já sincronizando dados via replicação a partir do ambiente atual
- **`--blue-green-deployment-name`** — um nome pra identificar essa operação de blue/green específica
- **`--source`** — o ARN do cluster atual (o "blue"); usamos outro comando `aws rds describe-db-clusters` aninhado só pra obter esse ARN automaticamente
- **`--target-engine-version`** — para qual versão da engine o ambiente "green" deve ser criado (o teste do upgrade em si)
- **`--target-db-cluster-parameter-group-name`** — qual parameter group usar no ambiente novo (parameter groups são específicos por versão major da engine)

Depois de validar o ambiente "green" (testando a aplicação apontada pra ele), você promove com:

```bash
aws rds switchover-blue-green-deployment \
  --blue-green-deployment-identifier <identificador-retornado-no-comando-anterior>
```

**O que esse comando faz:** promove o ambiente "green" a produção, trocando os endpoints de forma controlada — o "blue" antigo vira standby (útil pra rollback rápido, se necessário logo após a troca).

A troca de "blue" para "green" costuma levar menos de 1 minuto de downtime, muito menor que um upgrade in-place tradicional.

---

## Tópico 7 — Migração (conceito)

**O que este tópico aborda:** como trazer dados de um banco já existente (on-premise, EC2, outro provedor de nuvem) para dentro deste cluster Aurora, com o mínimo de interrupção possível.

Para migrar dados de um banco existente para este cluster Aurora, a ferramenta padrão é o **DMS (Database Migration Service)**:

- **Migração homogênea** (ex: PostgreSQL → Aurora PostgreSQL): mais simples, o DMS replica os dados quase diretamente, já que a estrutura (schema) é compatível
- **Migração heterogênea** (ex: Oracle → Aurora PostgreSQL): exige primeiro o **SCT (Schema Conversion Tool)**, que converte objetos de banco (procedures, tipos específicos da engine de origem) para o equivalente na engine de destino, antes do DMS migrar os dados propriamente ditos

O DMS suporta **CDC (Change Data Capture)**: depois da carga inicial completa, ele continua replicando mudanças em tempo real (cada INSERT/UPDATE/DELETE feito na origem), permitindo fazer o cutover final (a troca definitiva de qual banco está em produção) com o mínimo de downtime possível.

---

## Tópico 8 — Custo (conceitos para discutir em entrevista)

**O que este tópico aborda:** onde o dinheiro realmente vai quando se opera um banco Aurora/RDS, e quais decisões de arquitetura impactam a fatura.

- **On-Demand vs Reserved Instances**: para cargas previsíveis e de longa duração, Reserved Instances (comprometendo-se por 1 ou 3 anos) reduzem custo significativamente comparado a pagar On-Demand (por hora, sem compromisso).
- **Aurora paga por I/O**: diferente do RDS tradicional (que cobra por storage provisionado fixo, independente do uso), o Aurora cobra pelo storage realmente usado **mais** pelo volume de operações de I/O (leitura/escrita). Uma aplicação com muita escrita/leitura pode ter uma fatura de I/O maior do que se espera olhando só pro tamanho do banco em GB. Isso costuma pegar times de surpresa.
- **Aurora Serverless v2 vs provisionado**: compensa para cargas intermitentes (ex: ambiente de homologação usado só em horário comercial, ociosidade no resto do tempo); para cargas constantes e altas, instância provisionada reservada tende a ser mais barata no total.

---

## Limpeza

```bash
terraform destroy
```

**O que esse comando faz:** remove todos os recursos criados por este projeto Terraform — chave KMS, Security Groups, o cluster Aurora inteiro (writer + readers), o RDS Proxy, e as configurações de auto scaling.

> Como `skip_final_snapshot = true` está definido (só para fins de lab), o destroy não vai criar um snapshot final automaticamente. Em qualquer ambiente real, isso deveria ser reavaliado — normalmente você quer um snapshot final antes de apagar um cluster de produção.

---

## Resumo de onde cada tópico foi coberto

| Tópico | O que aborda, resumidamente | Onde está no código | Comando de validação/teste |
|---|---|---|---|
| Multi-AZ / Failover | O que acontece quando o writer falha | `aurora.tf` (writer + readers em AZs diferentes) | `aws rds failover-db-cluster` |
| Backup / PITR | Recuperar dados de um ponto exato no passado | `aurora.tf` (`backup_retention_period`) | `aws rds restore-db-cluster-to-point-in-time` |
| Snapshot manual | Cópia retida indefinidamente, sob demanda | — (ação, não infra) | `aws rds create-db-cluster-snapshot` |
| Criptografia at-rest | Dados protegidos em disco | `kms.tf` + `aurora.tf` (`storage_encrypted`) | — |
| Criptografia in-transit | Dados protegidos na rede | `aurora.tf` (Cluster Parameter Group `rds.force_ssl`) | tentar conectar sem SSL |
| Secrets Manager + rotação | Senha master gerenciada e rotacionada automaticamente | `aurora.tf` (`manage_master_user_password`) | `aws secretsmanager get-secret-value` |
| IAM Database Authentication | Autenticar sem senha fixa, via token IAM | `iam.tf` + `aurora.tf` (`iam_database_authentication_enabled`) | `aws rds generate-db-auth-token` |
| RDS Proxy | Pool de conexões, evita esgotar `max_connections` | `proxy.tf` | conectar via `proxy_endpoint` |
| Performance Insights | Identificar queries lentas e gargalos | `aurora.tf` (por instância) | `aws pi get-resource-metrics` |
| Enhanced Monitoring | Métricas de SO em alta granularidade | `iam.tf` + `aurora.tf` (`monitoring_interval`) | `aws logs tail RDSOSMetrics` |
| Auto scaling de réplicas | Adicionar/remover readers automaticamente | `autoscaling.tf` | `aws application-autoscaling describe-scaling-activities` |
| Blue/Green Deployment | Testar upgrades com segurança antes de promover | — (CLI, sem resource Terraform ainda) | `aws rds create-blue-green-deployment` |
| Migração (DMS) | Trazer dados de outro banco pra este cluster | — (conceitual) | fora do escopo deste lab |
