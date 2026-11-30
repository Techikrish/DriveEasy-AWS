output "vpc_id" {
  description = "VPC ID."
  value       = aws_vpc.this.id
}

output "vpc_cidr_block" {
  description = "VPC CIDR block."
  value       = aws_vpc.this.cidr_block
}

output "availability_zones" {
  description = "Availability Zones used by the VPC."
  value       = local.azs
}

output "public_subnet_ids" {
  description = "Public subnet IDs, used by the ALB and NAT Gateways."
  value       = aws_subnet.public[*].id
}

output "app_subnet_ids" {
  description = "Private application subnet IDs, used by the EC2 Auto Scaling group."
  value       = aws_subnet.app[*].id
}

output "data_subnet_ids" {
  description = "Private data subnet IDs, used by RDS."
  value       = aws_subnet.data[*].id
}

output "nat_gateway_public_ips" {
  description = "Elastic IPs of the NAT Gateways. Useful when a partner needs to allow-list you."
  value       = aws_eip.nat[*].public_ip
}
