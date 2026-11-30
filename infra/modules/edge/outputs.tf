output "bucket_name" {
  description = "Private S3 bucket that holds the SPA build."
  value       = aws_s3_bucket.web.id
}

output "bucket_arn" {
  description = "ARN of the SPA bucket."
  value       = aws_s3_bucket.web.arn
}

output "distribution_id" {
  description = "CloudFront distribution ID."
  value       = aws_cloudfront_distribution.web.id
}

output "distribution_arn" {
  description = "CloudFront distribution ARN."
  value       = aws_cloudfront_distribution.web.arn
}

output "distribution_domain_name" {
  description = "CloudFront hostname, for example d111111abcdef8.cloudfront.net."
  value       = aws_cloudfront_distribution.web.domain_name
}

output "distribution_hosted_zone_id" {
  description = "CloudFront hosted zone ID for Route 53 alias records."
  value       = aws_cloudfront_distribution.web.hosted_zone_id
}
