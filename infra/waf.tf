# ---------------------------------------------------------------------------
# AWS WAF in front of the ALB
#
# WAF inspects HTTP requests before they reach the application. Four rules run
# in priority order:
#
#   0  RateLimitPerIp                  block a flood from one address
#   1  AWSManagedRulesCommonRuleSet    the OWASP-style baseline
#   2  AWSManagedRulesKnownBadInputs   known exploit patterns
#   3  AWSManagedRulesAmazonIpReputation  addresses with a bad AWS reputation
#
# Managed rule groups are maintained by AWS. That is a large security win for
# a small team, but they are not free of false positives. The comment in the
# common rule set explains how to roll them out safely.
# ---------------------------------------------------------------------------

resource "aws_wafv2_web_acl" "this" {
  name        = "${local.name}-alb"
  description = "Managed protections and a per-IP rate limit for the DriveEasy API."
  scope       = "REGIONAL"

  # Anything not explicitly blocked is allowed. The rules below add blocks.
  default_action {
    allow {}
  }

  # Priority 0 is the cheapest rule: it runs before the managed rule groups.
  # A single IP is limited to `waf_rate_limit` requests in any five-minute
  # window. This is not a DDoS cure (AWS Shield handles volumetric attacks),
  # but it stops a naive script from hammering the API.
  rule {
    name     = "RateLimitPerIp"
    priority = 0

    action {
      block {}
    }

    statement {
      rate_based_statement {
        limit              = var.waf_rate_limit
        aggregate_key_type = "IP"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${local.name}-rate-limit"
      sampled_requests_enabled   = true
    }
  }

  # The AWS baseline for common web attacks: bad bots, XSS probes, path
  # traversal, and similar. In a real rollout, start with `count {}` instead
  # of `none {}`, watch the sampled requests for a week, then switch to block.
  rule {
    name     = "AWSManagedRulesCommonRuleSet"
    priority = 1

    override_action {
      none {}
    }

    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesCommonRuleSet"
        vendor_name = "AWS"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${local.name}-common-rules"
      sampled_requests_enabled   = true
    }
  }

  # Rejects requests that contain known exploit payloads, regardless of
  # whether they target this application.
  rule {
    name     = "AWSManagedRulesKnownBadInputsRuleSet"
    priority = 2

    override_action {
      none {}
    }

    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesKnownBadInputsRuleSet"
        vendor_name = "AWS"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${local.name}-bad-inputs"
      sampled_requests_enabled   = true
    }
  }

  # Blocks source addresses that AWS has recently seen attacking other
  # customers. This changes over time and needs no tuning.
  rule {
    name     = "AWSManagedRulesAmazonIpReputationList"
    priority = 3

    override_action {
      none {}
    }

    statement {
      managed_rule_group_statement {
        name        = "AWSManagedRulesAmazonIpReputationList"
        vendor_name = "AWS"
      }
    }

    visibility_config {
      cloudwatch_metrics_enabled = true
      metric_name                = "${local.name}-ip-reputation"
      sampled_requests_enabled   = true
    }
  }

  visibility_config {
    cloudwatch_metrics_enabled = true
    metric_name                = "${local.name}-web-acl"
    sampled_requests_enabled   = true
  }

  tags = local.tags
}

# A web ACL does nothing until it is associated with a resource. This is the
# line that puts WAF in front of the ALB.
resource "aws_wafv2_web_acl_association" "alb" {
  resource_arn = aws_lb.this.arn
  web_acl_arn  = aws_wafv2_web_acl.this.arn
}
