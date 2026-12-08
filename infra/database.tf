# ---------------------------------------------------------------------------
# Database: RDS PostgreSQL and its password
#
# The booking guarantee lives in PostgreSQL, not in Python. RDS gives us a
# managed database with backups and, when `db_multi_az = true`, a synchronous
# standby in another AZ.
#
# The database is private: no public address, no egress rules on its security
# group, and inbound traffic only from the app instances. The data subnets
# share the private route table in this lab, so the security group is the
# boundary that stops RDS from starting an outbound connection.
# ---------------------------------------------------------------------------

# Generate the master password. `special = false` keeps the password safe in
# a URL without percent-encoding. Terraform stores the result in state, which
# is why the state bucket must be treated as a secret.
resource "random_password" "db" {
  length  = 32
  special = false
}

# RDS must be placed in a subnet group, which is just a named list of
# subnets. Two data subnets in different AZs let RDS create a standby there
# when multi_az is enabled.
resource "aws_db_subnet_group" "this" {
  name       = "${local.name}-db"
  subnet_ids = aws_subnet.data[*].id

  tags = merge(local.tags, { Name = "${local.name}-db" })
}

# The database instance. The comments below focus on the settings that
# change cost, safety, or recovery behaviour.
resource "aws_db_instance" "this" {
  identifier = "${local.name}-db"

  engine         = "postgres"
  engine_version = var.db_engine_version
  instance_class = var.db_instance_class

  db_name  = local.db_name
  username = local.db_username
  password = random_password.db.result
  port     = local.db_port

  # Put the database in the private data subnets and attach the database
  # security group. `publicly_accessible = false` is the default, but stating
  # it makes the security decision visible in review.
  db_subnet_group_name   = aws_db_subnet_group.this.name
  vpc_security_group_ids = [aws_security_group.db.id]
  publicly_accessible    = false

  # Start with 20 GiB and let RDS grow to 100 GiB. gp3 is cheaper and faster
  # than the old gp2 default for this size. Encryption at rest is mandatory.
  allocated_storage     = 20
  max_allocated_storage = 100
  storage_type          = "gp3"
  storage_encrypted     = true

  # Multi-AZ doubles the instance cost. It is the correct production choice
  # and is required for the failover lab. The default is false for cost.
  multi_az = var.db_multi_az

  # Automated backups are separate from Multi-AZ. A standby protects against
  # an AZ failure; backups protect against a bad migration or a dropped table.
  backup_retention_period = 7
  backup_window           = "03:00-04:00"
  maintenance_window      = "sun:04:00-sun:05:00"

  # Apply minor upgrades during the maintenance window. `apply_immediately`
  # is convenient in a lab; in production, leave it false and use the window.
  auto_minor_version_upgrade = true
  apply_immediately          = true
  copy_tags_to_snapshot      = true

  # When deletion protection is off, also delete the automated backups so a
  # lab teardown does not leave billable snapshots behind.
  delete_automated_backups = !var.db_deletion_protection

  # These two settings are the difference between a safe production database
  # and an accidental data loss. A lab defaults to "easy to delete"; flip both
  # before you put real bookings in it.
  deletion_protection       = var.db_deletion_protection
  skip_final_snapshot       = var.db_skip_final_snapshot
  final_snapshot_identifier = var.db_skip_final_snapshot ? null : "${local.name}-final"

  # Ship PostgreSQL logs to CloudWatch. This is how you see slow queries,
  # failed logins, and constraint errors after the fact.
  enabled_cloudwatch_logs_exports = ["postgresql"]
  performance_insights_enabled    = false
  monitoring_interval             = 0

  tags = merge(local.tags, { Name = "${local.name}-db" })
}

# The secret is the contract between Terraform and the EC2 boot script. The
# instance reads this ARN at boot; it never contains a password in user data.
# `recovery_window_in_days = 0` makes a lab teardown immediate. Production
# should use 7-30 days so a deleted secret can be recovered.
resource "aws_secretsmanager_secret" "db" {
  name                    = "${local.name}/database"
  description             = "DriveEasy PostgreSQL credentials. Read by EC2 at boot."
  recovery_window_in_days = 0

  tags = merge(local.tags, { Name = "${local.name}-database" })
}

# Store both the individual fields and a ready-to-use SQLAlchemy URL. The app
# reads `url`; the fields make the secret readable by a human during a lab.
resource "aws_secretsmanager_secret_version" "db" {
  secret_id = aws_secretsmanager_secret.db.id

  secret_string = jsonencode({
    username = local.db_username
    password = random_password.db.result
    host     = aws_db_instance.this.address
    port     = local.db_port
    dbname   = local.db_name
    url      = "postgresql+psycopg://${local.db_username}:${random_password.db.result}@${aws_db_instance.this.address}:${local.db_port}/${local.db_name}?sslmode=require"
  })
}
