# DATA SOURCE: VPC default da conta/regiao (mesma logica ja usada nos labs
# de ECS e Lambda — evita hardcodar IDs, funciona em qualquer conta)
data "aws_vpc" "default" {
  default = true
}

# DATA SOURCE: subnets da VPC default. O Aurora exige um DB Subnet Group
# com subnets em pelo menos 2 AZs diferentes — e por isso que Multi-AZ
# so funciona se a VPC tiver subnets espalhadas em mais de uma zona
data "aws_subnets" "default" {
  filter {
    name   = "vpc-id"
    values = [data.aws_vpc.default.id]
  }
}

data "aws_caller_identity" "current" {}

# DATA SOURCE: usado para montar a policy de IAM Database Authentication
# mais adiante — precisa saber a regiao e o account id para construir o
# ARN do "banco de dados" no formato que o IAM espera
data "aws_region" "current" {}
