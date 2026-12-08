# ---------------------------------------------------------------------------
# Load balancer: the public door to the API
#
# The ALB lives in the public subnets and forwards requests to healthy EC2
# instances in the private app subnets. It is the only resource that accepts
# API traffic from the internet.
#
# Two listeners:
#   80  -> redirect to 443 when a certificate exists, otherwise forward
#   443 -> forward (created only when DNS and ACM are configured)
#
# The target group's health check is what makes "healthy" mean "the app can
# answer HTTP", not just "the VM is running".
# ---------------------------------------------------------------------------

resource "aws_lb" "this" {
  name               = "${local.name}-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [aws_security_group.alb.id]
  subnets            = aws_subnet.public[*].id

  # Deletion protection is off for the lab so teardown works. Turn it on for
  # a real deployment; it is the load balancer equivalent of RDS deletion
  # protection.
  enable_deletion_protection = false

  # Reject malformed headers instead of forwarding them to the app.
  drop_invalid_header_fields = true

  # Close idle connections after 60 seconds. Long-lived uploads go directly
  # to S3, so the API does not need a long timeout.
  idle_timeout = 60

  tags = merge(local.tags, { Name = "${local.name}-alb" })
}

# A target group is the list of instances the ALB may send traffic to. The
# Auto Scaling group registers instances here automatically.
resource "aws_lb_target_group" "api" {
  name        = "${local.name}-api"
  port        = local.app_port
  protocol    = "HTTP"
  vpc_id      = aws_vpc.this.id
  target_type = "instance"

  # Give in-flight requests 30 seconds to finish before removing an instance.
  deregistration_delay = 30

  health_check {
    enabled             = true
    healthy_threshold   = 2
    unhealthy_threshold = 3
    interval            = 15
    timeout             = 5
    path                = "/health"
    protocol            = "HTTP"
    matcher             = "200"
  }

  tags = merge(local.tags, { Name = "${local.name}-api" })
}

# Port 80 is kept for two reasons: it redirects to HTTPS when a certificate
# exists, and it serves the API directly when you have no domain yet.
resource "aws_lb_listener" "http" {
  load_balancer_arn = aws_lb.this.arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type = local.dns_enabled ? "redirect" : "forward"

    # A forward action needs a target group; a redirect action must not have
    # one. The conditional keeps both branches valid.
    target_group_arn = local.dns_enabled ? null : aws_lb_target_group.api.arn

    dynamic "redirect" {
      for_each = local.dns_enabled ? [1] : []

      content {
        port        = "443"
        protocol    = "HTTPS"
        status_code = "HTTP_301"
      }
    }
  }

  tags = local.tags
}

# The HTTPS listener exists only when a validated certificate exists. The
# certificate is created in dns.tf and validated with a Route 53 record.
resource "aws_lb_listener" "https" {
  count = local.dns_enabled ? 1 : 0

  load_balancer_arn = aws_lb.this.arn
  port              = 443
  protocol          = "HTTPS"
  certificate_arn   = aws_acm_certificate_validation.api[0].certificate_arn
  ssl_policy        = "ELBSecurityPolicy-TLS13-1-2-2021-06"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.api.arn
  }

  tags = local.tags
}
