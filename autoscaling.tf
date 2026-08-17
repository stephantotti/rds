# AUTO SCALING DE READ REPLICAS: diferente do auto scaling do ECS (que
# ajusta quantidade de TASKS), aqui o Aurora ajusta a quantidade de
# instancias READER, adicionando ou removendo replicas de leitura
# automaticamente conforme a carga de CPU media dos readers existentes.
#
# Isso e escalabilidade HORIZONTAL de leitura — o writer nunca escala
# horizontalmente (so verticalmente, trocando a instance_class), mas os
# readers sim, pois cada um e uma copia independente de computo sobre o
# mesmo storage compartilhado.

resource "aws_appautoscaling_target" "aurora_replicas" {
  service_namespace  = "rds"
  resource_id         = "cluster:${aws_rds_cluster.this.cluster_identifier}"
  scalable_dimension   = "rds:cluster:ReadReplicaCount"
  min_capacity          = var.min_reader_count
  max_capacity           = var.max_reader_count
}

resource "aws_appautoscaling_policy" "aurora_replicas_cpu" {
  name               = "${var.project_name}-replica-cpu-scaling"
  policy_type        = "TargetTrackingScaling"
  service_namespace  = aws_appautoscaling_target.aurora_replicas.service_namespace
  resource_id         = aws_appautoscaling_target.aurora_replicas.resource_id
  scalable_dimension   = aws_appautoscaling_target.aurora_replicas.scalable_dimension

  target_tracking_scaling_policy_configuration {
    predefined_metric_specification {
      predefined_metric_type = "RDSReaderAverageCPUUtilization"
    }
    target_value       = 60.0 # tenta manter a CPU media dos readers em 60%
    scale_in_cooldown   = 300 # espera 5 min antes de remover uma replica (evita oscilacao)
    scale_out_cooldown  = 120 # espera 2 min antes de adicionar outra (reage mais rapido a picos)
  }
}
