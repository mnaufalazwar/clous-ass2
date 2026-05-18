data "aws_ssm_parameter" "al2023_ami" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

locals {
  workers = {
    fixed_size = {
      asg_name = "${var.project_name}-worker-fixed"
      lt_name  = "${var.project_name}-lt-worker-fixed"
      script   = "worker_fixed_size.py"
    }
    paragraph_aware = {
      asg_name = "${var.project_name}-worker-paragraph"
      lt_name  = "${var.project_name}-lt-worker-paragraph"
      script   = "worker_paragraph_aware.py"
    }
  }
}

resource "aws_lb" "web" {
  name               = "${var.project_name}-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = aws_subnet.public[*].id
}

resource "aws_lb_target_group" "web" {
  name     = "${var.project_name}-tg-web"
  port     = 5000
  protocol = "HTTP"
  vpc_id   = aws_vpc.main.id

  health_check {
    enabled             = true
    healthy_threshold   = 2
    unhealthy_threshold = 3
    timeout             = 5
    interval            = 30
    path                = "/"
    protocol            = "HTTP"
    matcher             = "200"
  }
}

resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.web.arn
  port              = "80"
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.web.arn
  }
}

resource "aws_launch_template" "web" {
  name_prefix   = "${var.project_name}-web-"
  image_id      = data.aws_ssm_parameter.al2023_ami.value
  instance_type = var.instance_type_web

  iam_instance_profile {
    name = local.web_instance_profile_for_lt
  }

  vpc_security_group_ids = [aws_security_group.web.id]

  user_data = base64encode(templatefile("${path.module}/templates/web_user_data.sh", {
    region       = var.aws_region
    s3_bucket    = aws_s3_bucket.uploads.id
    database_url = local.database_url
  }))

  tag_specifications {
    resource_type = "instance"
    tags = {
      Name = "${var.project_name}-web"
      Role = "web"
    }
  }

  lifecycle {
    create_before_destroy = true
  }

  depends_on = [
    aws_db_instance.main,
    aws_s3_object.app_bundle,
  ]
}

resource "aws_autoscaling_group" "web" {
  name                      = "${var.project_name}-asg-web"
  desired_capacity          = var.web_asg_desired
  min_size                  = 1
  max_size                  = var.web_asg_max
  health_check_grace_period = 600
  health_check_type         = "ELB"
  vpc_zone_identifier       = aws_subnet.private[*].id
  target_group_arns         = [aws_lb_target_group.web.arn]

  launch_template {
    id      = aws_launch_template.web.id
    version = "$Latest"
  }

  tag {
    key                 = "Name"
    value               = "${var.project_name}-web"
    propagate_at_launch = true
  }

  depends_on = [
    aws_db_instance.main,
    aws_nat_gateway.main,
    aws_lb_listener.http,
  ]
}

resource "aws_launch_template" "worker" {
  for_each = local.workers

  name_prefix   = "${each.value.lt_name}-"
  image_id      = data.aws_ssm_parameter.al2023_ami.value
  instance_type = var.instance_type_worker

  iam_instance_profile {
    name = local.worker_instance_profile_for_lt
  }

  vpc_security_group_ids = [aws_security_group.worker.id]

  user_data = base64encode(templatefile("${path.module}/templates/worker_user_data.sh", {
    region                    = var.aws_region
    s3_bucket                 = aws_s3_bucket.uploads.id
    database_url              = local.database_url
    fixed_size_queue_url      = aws_sqs_queue.fixed_size.url
    paragraph_aware_queue_url = aws_sqs_queue.paragraph_aware.url
    worker_script             = each.value.script
  }))

  tag_specifications {
    resource_type = "instance"
    tags = {
      Name = "${var.project_name}-worker-${each.key}"
      Role = "worker-${each.key}"
    }
  }

  lifecycle {
    create_before_destroy = true
  }

  depends_on = [
    aws_db_instance.main,
    aws_s3_object.app_bundle,
  ]
}

resource "aws_autoscaling_group" "worker" {
  for_each = local.workers

  name                      = each.value.asg_name
  desired_capacity          = 1
  min_size                  = 1
  max_size                  = 1
  health_check_grace_period = 120
  health_check_type         = "EC2"
  vpc_zone_identifier       = aws_subnet.private[*].id

  launch_template {
    id      = aws_launch_template.worker[each.key].id
    version = "$Latest"
  }

  tag {
    key                 = "Name"
    value               = "${var.project_name}-worker-${each.key}"
    propagate_at_launch = true
  }

  depends_on = [
    aws_db_instance.main,
    aws_nat_gateway.main,
  ]
}
