job "nomad-autoscaler" {
  datacenters = ["enytc-dc1"] # Will expand to enytc-dc2 during multi-region peering

  # Deploys as a single resilient daemon dynamically floating on the data plane
  type = "service"

  group "autoscaler" {
    network {
      port "http" {}
    }

    task "autoscaler" {
      driver = "containerd"

      config {
        image           = "hashicorp/nomad-autoscaler:0.4.1"
        user            = "nonroot:nonroot"
        readonly_rootfs = true
      }

      # The Autoscaler requires an explicit Nomad token and AWS IAM credentials.
      # Because the EC2 instance running this container inherently possesses the
      # AWS IAM Instance Profile (`hashistack_node`), the Autoscaler SDK natively
      # authenticates against the AWS ASG APIs without needing static secret keys.
      template {
        data = <<EOF
nomad {
  address = "http://nomad.service.consul:4646"
}

telemetry {
  prometheus_metrics = true
}

apm "nomad-apm" {
  driver = "nomad-apm"
}

target "aws-asg-clients" {
  driver = "aws-asg"
  config = {
    # Natively maps directly to the absolute AWS Auto Scaling Group names
    aws_asg_name = "enytc-primary-clients-asg"
  }
}

strategy "target-value" {
  driver = "target-value"
}
EOF
        destination = "local/autoscaler.hcl"
      }

      # This scaling policy instructs the autoscaler to violently add AWS EC2 nodes
      # the moment the global CPU or Memory utilization across the cluster eclipses
      # the variable thresholds configured in Terraform.
      template {
        data = <<EOF
scaling "cluster-cpu" {
  enabled = true
  target  = "aws-asg-clients"
  
  policy {
    cooldown            = "2m"
    evaluation_interval = "10s"

    check "high-cpu" {
      source = "nomad-apm"
      query  = "percentage-allocated-cpu"
      
      strategy "target-value" {
        target = ${var.autoscaler_cpu_threshold}
      }
    }
  }
}

scaling "cluster-mem" {
  enabled = true
  target  = "aws-asg-clients"
  
  policy {
    cooldown            = "2m"
    evaluation_interval = "10s"

    check "high-mem" {
      source = "nomad-apm"
      query  = "percentage-allocated-memory"
      
      strategy "target-value" {
        target = ${var.autoscaler_mem_threshold}
      }
    }
  }
}
EOF
        destination = "local/policies.hcl"
      }

      resources {
        cpu    = 200
        memory = 256
      }
    }
  }
}
