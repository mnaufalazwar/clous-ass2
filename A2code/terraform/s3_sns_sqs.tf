resource "random_id" "bucket_suffix" {
  byte_length = 4
}

resource "aws_s3_bucket" "uploads" {
  bucket        = "${var.project_name}-uploads-${random_id.bucket_suffix.hex}"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "uploads" {
  bucket = aws_s3_bucket.uploads.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "uploads" {
  bucket = aws_s3_bucket.uploads.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

data "archive_file" "app" {
  type        = "zip"
  source_dir  = "${path.module}/../aws"
  output_path = "${path.module}/.build/app.zip"
  excludes = [
    "__pycache__",
    ".venv",
    "*.pyc",
    ".pytest_cache",
    ".mypy_cache",
    ".git",
  ]
}

resource "aws_s3_object" "app_bundle" {
  bucket = aws_s3_bucket.uploads.id
  key    = "bootstrap/app.zip"
  source = data.archive_file.app.output_path
  etag   = data.archive_file.app.output_md5
}

resource "aws_sns_topic" "pdf_events" {
  name = "${var.project_name}-s3-upload-events"
}

data "aws_iam_policy_document" "sns_s3_publish" {
  statement {
    sid    = "AllowS3BucketPublish"
    effect = "Allow"
    principals {
      type        = "Service"
      identifiers = ["s3.amazonaws.com"]
    }
    actions   = ["SNS:Publish"]
    resources = [aws_sns_topic.pdf_events.arn]
    condition {
      test     = "ArnLike"
      variable = "aws:SourceArn"
      values   = [aws_s3_bucket.uploads.arn]
    }
  }
}

resource "aws_sns_topic_policy" "pdf_events" {
  arn    = aws_sns_topic.pdf_events.arn
  policy = data.aws_iam_policy_document.sns_s3_publish.json
}

resource "aws_sqs_queue" "fixed_size" {
  name                       = "${var.project_name}-fixed-size"
  visibility_timeout_seconds = 300
  receive_wait_time_seconds  = 20
}

resource "aws_sqs_queue" "paragraph_aware" {
  name                       = "${var.project_name}-paragraph-aware"
  visibility_timeout_seconds = 300
  receive_wait_time_seconds  = 20
}

data "aws_iam_policy_document" "sqs_fixed_policy" {
  statement {
    sid    = "AllowSNS"
    effect = "Allow"
    principals {
      type        = "Service"
      identifiers = ["sns.amazonaws.com"]
    }
    actions   = ["SQS:SendMessage"]
    resources = [aws_sqs_queue.fixed_size.arn]
    condition {
      test     = "ArnEquals"
      variable = "aws:SourceArn"
      values   = [aws_sns_topic.pdf_events.arn]
    }
  }
}

data "aws_iam_policy_document" "sqs_paragraph_policy" {
  statement {
    sid    = "AllowSNS"
    effect = "Allow"
    principals {
      type        = "Service"
      identifiers = ["sns.amazonaws.com"]
    }
    actions   = ["SQS:SendMessage"]
    resources = [aws_sqs_queue.paragraph_aware.arn]
    condition {
      test     = "ArnEquals"
      variable = "aws:SourceArn"
      values   = [aws_sns_topic.pdf_events.arn]
    }
  }
}

resource "aws_sqs_queue_policy" "fixed_size" {
  queue_url = aws_sqs_queue.fixed_size.id
  policy    = data.aws_iam_policy_document.sqs_fixed_policy.json
}

resource "aws_sqs_queue_policy" "paragraph_aware" {
  queue_url = aws_sqs_queue.paragraph_aware.id
  policy    = data.aws_iam_policy_document.sqs_paragraph_policy.json
}

resource "aws_sns_topic_subscription" "to_fixed" {
  topic_arn            = aws_sns_topic.pdf_events.arn
  protocol             = "sqs"
  endpoint             = aws_sqs_queue.fixed_size.arn
  raw_message_delivery = true
}

resource "aws_sns_topic_subscription" "to_paragraph" {
  topic_arn            = aws_sns_topic.pdf_events.arn
  protocol             = "sqs"
  endpoint             = aws_sqs_queue.paragraph_aware.arn
  raw_message_delivery = true
}

resource "aws_s3_bucket_notification" "upload_events" {
  bucket = aws_s3_bucket.uploads.id

  topic {
    topic_arn     = aws_sns_topic.pdf_events.arn
    events        = ["s3:ObjectCreated:*"]
    filter_prefix = "uploads/"
  }

  depends_on = [
    aws_sns_topic_policy.pdf_events,
    aws_sns_topic_subscription.to_fixed,
    aws_sns_topic_subscription.to_paragraph,
  ]
}
