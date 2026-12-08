# ---------------------------------------------------------------------------
# Security groups: the traffic rules between tiers
#
# A security group is a stateful firewall attached to a resource. "Stateful"
# means a reply to an allowed request is allowed automatically; you do not
# need a matching reverse rule.
#
# THE TRAFFIC MATRIX
#
#   internet -> ALB          80, 443     public web traffic
#   ALB      -> app          8000        forwarded API requests
#   app      -> RDS          5432        SQL
#   app      -> internet     443         AWS APIs (Secrets Manager, SSM, S3)
#   app      -> VPC resolver 53 UDP/TCP  DNS lookups
#   app      -> time service 123 UDP     clock sync
#   RDS      -> anywhere     none        RDS never starts a connection
#
# WHY THREE GROUPS INSTEAD OF ONE
# One group would let the ALB talk to the database and the database talk to
# the internet. Separate groups make each boundary explicit and reviewable.
#
# WHY THE RULES ARE SEPARATE RESOURCES
# The ALB's egress rule refers to the app group, and the app's ingress rule
# refers back to the ALB. If those rules were inline inside the groups,
# Terraform would have a dependency cycle. Separate rule resources break it.
# ---------------------------------------------------------------------------

# The public-facing group. Only the ALB uses it.
resource "aws_security_group" "alb" {
  name        = "${local.name}-alb"
  description = "Public HTTP/HTTPS ingress for the DriveEasy ALB."
  vpc_id      = aws_vpc.this.id

  # Remove AWS's default "allow all outbound" rule. The only egress this
  # group needs is the explicit ALB-to-app rule below.
  egress = []

  tags = merge(local.tags, { Name = "${local.name}-alb" })
}

# The EC2 group. No public address, so the only inbound path is the ALB.
resource "aws_security_group" "app" {
  name        = "${local.name}-app"
  description = "DriveEasy API instances. Only the ALB may reach the app port."
  vpc_id      = aws_vpc.this.id

  # Remove the default allow-all egress. Every outbound path is listed below.
  egress = []

  tags = merge(local.tags, { Name = "${local.name}-app" })
}

# The RDS group. Accepts PostgreSQL from the app group and nothing else.
resource "aws_security_group" "db" {
  name        = "${local.name}-db"
  description = "DriveEasy RDS PostgreSQL. Only application instances may connect."
  vpc_id      = aws_vpc.this.id

  # RDS does not initiate connections. No egress rules are needed.
  egress = []

  tags = merge(local.tags, { Name = "${local.name}-db" })
}

# HTTP is open so the ALB can redirect it to HTTPS. When no domain is
# configured, this listener serves the API directly, which is why the rule
# stays even if you do not plan to use plain HTTP.
resource "aws_vpc_security_group_ingress_rule" "alb_http" {
  security_group_id = aws_security_group.alb.id
  description       = "HTTP from the internet; redirected to HTTPS when a certificate exists."
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 80
  to_port           = 80
}

# HTTPS from the internet. This is the real API entry point once a
# certificate is attached.
resource "aws_vpc_security_group_ingress_rule" "alb_https" {
  security_group_id = aws_security_group.alb.id
  description       = "HTTPS from the internet."
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

# The ALB may forward requests only to the app group, not to the database or
# to arbitrary internet addresses.
resource "aws_vpc_security_group_egress_rule" "alb_to_app" {
  security_group_id            = aws_security_group.alb.id
  description                  = "Forward requests to API instances."
  referenced_security_group_id = aws_security_group.app.id
  ip_protocol                  = "tcp"
  from_port                    = local.app_port
  to_port                      = local.app_port
}

# The mirror of the rule above. Traffic is allowed only when the source is
# the ALB group, not any address in the VPC.
resource "aws_vpc_security_group_ingress_rule" "app_from_alb" {
  security_group_id            = aws_security_group.app.id
  description                  = "API traffic from the ALB only."
  referenced_security_group_id = aws_security_group.alb.id
  ip_protocol                  = "tcp"
  from_port                    = local.app_port
  to_port                      = local.app_port
}

# The API needs PostgreSQL. Naming the database group means a compromised
# instance cannot connect to some other database that happens to be in the VPC.
resource "aws_vpc_security_group_egress_rule" "app_to_db" {
  security_group_id            = aws_security_group.app.id
  description                  = "PostgreSQL to the DriveEasy RDS instance."
  referenced_security_group_id = aws_security_group.db.id
  ip_protocol                  = "tcp"
  from_port                    = local.db_port
  to_port                      = local.db_port
}

# The instance calls Secrets Manager at boot, SSM for debugging, and S3 for
# release tarballs and images. All of those use HTTPS through the NAT Gateway
# or the S3 gateway endpoint.
resource "aws_vpc_security_group_egress_rule" "app_https" {
  security_group_id = aws_security_group.app.id
  description       = "HTTPS to AWS APIs through the NAT Gateway or S3 endpoint."
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
}

# DNS is easy to forget. Without these two rules, package installs, Secrets
# Manager, and RDS hostname resolution all fail with timeouts that look like
# network outages. UDP is the normal path; TCP is the fallback for large
# replies.
resource "aws_vpc_security_group_egress_rule" "app_dns_udp" {
  security_group_id = aws_security_group.app.id
  description       = "DNS to the VPC resolver over UDP."
  cidr_ipv4         = var.vpc_cidr
  ip_protocol       = "udp"
  from_port         = 53
  to_port           = 53
}

resource "aws_vpc_security_group_egress_rule" "app_dns_tcp" {
  security_group_id = aws_security_group.app.id
  description       = "DNS to the VPC resolver over TCP."
  cidr_ipv4         = var.vpc_cidr
  ip_protocol       = "tcp"
  from_port         = 53
  to_port           = 53
}

# The Amazon Time Sync Service is a link-local address. TLS certificates,
# JWT expiry, and database timestamps all depend on a correct clock, so this
# rule is part of correctness, not just operations.
resource "aws_vpc_security_group_egress_rule" "app_ntp" {
  security_group_id = aws_security_group.app.id
  description       = "NTP to the Amazon Time Sync Service."
  cidr_ipv4         = "169.254.169.123/32"
  ip_protocol       = "udp"
  from_port         = 123
  to_port           = 123
}

# The only inbound rule on the database. It names the app group rather than a
# CIDR, so the rule survives an instance replacement or a subnet change.
resource "aws_vpc_security_group_ingress_rule" "db_from_app" {
  security_group_id            = aws_security_group.db.id
  description                  = "PostgreSQL from API instances only."
  referenced_security_group_id = aws_security_group.app.id
  ip_protocol                  = "tcp"
  from_port                    = local.db_port
  to_port                      = local.db_port
}
