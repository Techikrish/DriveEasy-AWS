# ---------------------------------------------------------------------------
# Network: VPC, subnets, gateways, routes
#
# READ THIS FIRST IF NETWORKING IS NEW
#
# Think of the VPC as a private data center inside AWS. It is divided into
# subnets, and each subnet has a route table that answers one question:
# "where does traffic for this address go?"
#
#   public subnets   -> Internet Gateway -> the internet
#   app subnets      -> NAT Gateway      -> the internet (outbound only)
#   data subnets     -> private route table; RDS has no egress rule
#
# The ALB lives in the public subnets. EC2 lives in the app subnets. RDS lives
# in the data subnets. The data tier shares the private route table in this
# lab, but its security group removes every egress path, so RDS cannot start
# an outbound connection. Chapter 5 shows how to give it a route table with
# only the local route if you want that boundary enforced twice.
# ---------------------------------------------------------------------------

# Ask AWS which AZs are usable in this Region. We take the first N so the
# subnets are spread across distinct physical data centers.
data "aws_availability_zones" "available" {
  state = "available"
}

locals {
  azs = slice(data.aws_availability_zones.available.names, 0, var.availability_zone_count)

  # Split the VPC /16 into /20s. Four extra bits gives 16 possible /20 blocks.
  # 0-3 are public, 4-7 are app, 8-11 are data; the rest are unused headroom.
  # cidrsubnet(cidr, 4, index) is the Terraform function that does the math.
  public_subnets = [for i in range(var.availability_zone_count) : cidrsubnet(var.vpc_cidr, 4, i)]
  app_subnets    = [for i in range(var.availability_zone_count) : cidrsubnet(var.vpc_cidr, 4, i + 4)]
  data_subnets   = [for i in range(var.availability_zone_count) : cidrsubnet(var.vpc_cidr, 4, i + 8)]

  # One NAT Gateway keeps the lab cheap. One per AZ is resilient to an AZ
  # failure but doubles the fixed cost.
  nat_gateway_count = var.single_nat_gateway ? 1 : var.availability_zone_count
}

# The VPC itself. DNS support and hostnames are on because RDS, the ALB, and
# Secrets Manager all rely on DNS names.
resource "aws_vpc" "this" {
  cidr_block           = var.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true

  tags = merge(local.tags, { Name = "${local.name}-vpc" })
}

# The front door to the internet. Only public subnets route to it.
# Cost: free. Data transfer out is billed separately.
resource "aws_internet_gateway" "this" {
  vpc_id = aws_vpc.this.id

  tags = merge(local.tags, { Name = "${local.name}-igw" })
}

# Public subnets hold the ALB and the NAT Gateway. `map_public_ip_on_launch`
# gives any instance launched here a public address; the NAT Gateway uses its
# own Elastic IP and the ALB receives addresses automatically.
resource "aws_subnet" "public" {
  count = var.availability_zone_count

  vpc_id                  = aws_vpc.this.id
  cidr_block              = local.public_subnets[count.index]
  availability_zone       = local.azs[count.index]
  map_public_ip_on_launch = true

  tags = merge(local.tags, {
    Name = "${local.name}-public-${local.azs[count.index]}"
    Tier = "public"
  })
}

# App subnets hold the EC2 instances. They have no public IP. Outbound traffic
# leaves through the NAT Gateway; inbound traffic only arrives from the ALB.
resource "aws_subnet" "app" {
  count = var.availability_zone_count

  vpc_id            = aws_vpc.this.id
  cidr_block        = local.app_subnets[count.index]
  availability_zone = local.azs[count.index]

  tags = merge(local.tags, {
    Name = "${local.name}-app-${local.azs[count.index]}"
    Tier = "application"
  })
}

# Data subnets hold RDS. They share the private route table with the app
# tier, but the database security group has no egress rules. Only the app
# security group may reach the database port.
resource "aws_subnet" "data" {
  count = var.availability_zone_count

  vpc_id            = aws_vpc.this.id
  cidr_block        = local.data_subnets[count.index]
  availability_zone = local.azs[count.index]

  tags = merge(local.tags, {
    Name = "${local.name}-data-${local.azs[count.index]}"
    Tier = "data"
  })
}

# One route table shared by the public subnets. A route table is a list of
# rules; this one says "everything unknown goes to the Internet Gateway".
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.this.id

  tags = merge(local.tags, { Name = "${local.name}-public" })
}

resource "aws_route" "public_internet" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.this.id
}

# Attach the public route table to every public subnet. Without this
# association, the subnet has no route to the internet.
resource "aws_route_table_association" "public" {
  count = var.availability_zone_count

  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public.id
}

# A NAT Gateway needs a static public IP. This is what allows private
# instances to reach AWS APIs and package repositories without accepting
# inbound connections. Cost: about $0.005/hour while it exists.
resource "aws_eip" "nat" {
  count = local.nat_gateway_count

  domain = "vpc"

  tags = merge(local.tags, { Name = "${local.name}-nat-${count.index}" })
}

# The NAT Gateway translates private outbound traffic to its public IP.
# It lives in a public subnet and is the only egress path for app subnets.
resource "aws_nat_gateway" "this" {
  count = local.nat_gateway_count

  allocation_id = aws_eip.nat[count.index].id
  subnet_id     = aws_subnet.public[count.index].id

  tags = merge(local.tags, { Name = "${local.name}-nat-${count.index}" })

  # The NAT Gateway needs the Internet Gateway route to exist first.
  depends_on = [aws_internet_gateway.this]
}

# One private route table per AZ. Separate tables let each AZ point at its
# own NAT Gateway when `single_nat_gateway = false`.
resource "aws_route_table" "private" {
  count = var.availability_zone_count

  vpc_id = aws_vpc.this.id

  tags = merge(local.tags, { Name = "${local.name}-private-${local.azs[count.index]}" })
}

# Send private outbound traffic through the NAT Gateway. When the lab uses a
# single NAT, every AZ points at index 0. In the resilient configuration each
# AZ points at its own gateway.
resource "aws_route" "private_nat" {
  count = var.availability_zone_count

  route_table_id         = aws_route_table.private[count.index].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.this[var.single_nat_gateway ? 0 : count.index].id
}

# Attach the private route tables to both private tiers. App and data subnets
# share the same egress rule; the security groups decide what may talk to what.
resource "aws_route_table_association" "app" {
  count = var.availability_zone_count

  subnet_id      = aws_subnet.app[count.index].id
  route_table_id = aws_route_table.private[count.index].id
}

resource "aws_route_table_association" "data" {
  count = var.availability_zone_count

  subnet_id      = aws_subnet.data[count.index].id
  route_table_id = aws_route_table.private[count.index].id
}

# S3 traffic stays inside the AWS network. A gateway endpoint is free and
# removes NAT data-processing charges for release tarballs, car images, and
# booking documents. It is attached to the private route tables, so the app
# subnets use it automatically when the destination is S3.
resource "aws_vpc_endpoint" "s3" {
  vpc_id            = aws_vpc.this.id
  service_name      = "com.amazonaws.${var.aws_region}.s3"
  vpc_endpoint_type = "Gateway"
  route_table_ids   = aws_route_table.private[*].id

  tags = merge(local.tags, { Name = "${local.name}-s3-endpoint" })
}
