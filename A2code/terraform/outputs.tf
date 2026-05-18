output "alb_dns_name" {
  description = "Open this URL in a browser (HTTP port 80 → Flask on 5000)."
  value       = "http://${aws_lb.web.dns_name}"
}

output "s3_bucket_name" {
  description = "Upload bucket (Flask also writes under uploads/)."
  value       = aws_s3_bucket.uploads.id
}

output "sns_topic_arn" {
  description = "S3 ObjectCreated notifications are published here."
  value       = aws_sns_topic.pdf_events.arn
}

output "fixed_size_queue_url" {
  value = aws_sqs_queue.fixed_size.url
}

output "paragraph_aware_queue_url" {
  value = aws_sqs_queue.paragraph_aware.url
}

output "rds_endpoint" {
  description = "PostgreSQL host:port (same as in DATABASE_URL)."
  value       = "${aws_db_instance.main.address}:5432"
}

output "database_url" {
  description = "Full connection string for pgAdmin / debugging (sensitive)."
  value       = local.database_url
  sensitive   = true
}

output "db_username" {
  value = var.db_username
}

output "db_name" {
  value = var.db_name
}

output "vpc_id" {
  value = aws_vpc.main.id
}

output "private_subnet_ids" {
  value = aws_subnet.private[*].id
}

output "public_subnet_ids" {
  value = aws_subnet.public[*].id
}
