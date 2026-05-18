data "aws_iam_policy_document" "ec2_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

locals {
  create_custom_ec2_iam = trimspace(var.existing_ec2_instance_profile_name) == ""

  web_instance_profile_for_lt = local.create_custom_ec2_iam ? aws_iam_instance_profile.web[0].name : data.aws_iam_instance_profile.existing[0].name

  worker_instance_profile_for_lt = local.create_custom_ec2_iam ? aws_iam_instance_profile.worker[0].name : data.aws_iam_instance_profile.existing[0].name
}

data "aws_iam_instance_profile" "existing" {
  count = local.create_custom_ec2_iam ? 0 : 1
  name  = trimspace(var.existing_ec2_instance_profile_name)
}

resource "aws_iam_role" "web" {
  count = local.create_custom_ec2_iam ? 1 : 0

  name               = "${var.project_name}-web-ec2"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}

resource "aws_iam_role" "worker" {
  count = local.create_custom_ec2_iam ? 1 : 0

  name               = "${var.project_name}-worker-ec2"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
}

data "aws_iam_policy_document" "web_inline" {
  statement {
    sid    = "S3Uploads"
    effect = "Allow"
    actions = [
      "s3:PutObject",
      "s3:GetObject",
      "s3:ListBucket",
    ]
    resources = [
      aws_s3_bucket.uploads.arn,
      "${aws_s3_bucket.uploads.arn}/*",
    ]
  }

  statement {
    sid    = "BootstrapRead"
    effect = "Allow"
    actions = [
      "s3:GetObject",
    ]
    resources = ["${aws_s3_bucket.uploads.arn}/bootstrap/*"]
  }

  statement {
    sid    = "SSM"
    effect = "Allow"
    actions = [
      "ssm:UpdateInstanceInformation",
      "ssmmessages:CreateControlChannel",
      "ssmmessages:CreateDataChannel",
      "ssmmessages:OpenControlChannel",
      "ssmmessages:OpenDataChannel",
    ]
    resources = ["*"]
  }
}

data "aws_iam_policy_document" "worker_inline" {
  statement {
    sid    = "S3ReadUploads"
    effect = "Allow"
    actions = [
      "s3:GetObject",
      "s3:ListBucket",
    ]
    resources = [
      aws_s3_bucket.uploads.arn,
      "${aws_s3_bucket.uploads.arn}/*",
    ]
  }

  statement {
    sid    = "SQSConsume"
    effect = "Allow"
    actions = [
      "sqs:ReceiveMessage",
      "sqs:DeleteMessage",
      "sqs:GetQueueAttributes",
      "sqs:ChangeMessageVisibility",
    ]
    resources = [
      aws_sqs_queue.fixed_size.arn,
      aws_sqs_queue.paragraph_aware.arn,
    ]
  }

  statement {
    sid    = "BootstrapRead"
    effect = "Allow"
    actions = [
      "s3:GetObject",
    ]
    resources = ["${aws_s3_bucket.uploads.arn}/bootstrap/*"]
  }

  statement {
    sid    = "SSM"
    effect = "Allow"
    actions = [
      "ssm:UpdateInstanceInformation",
      "ssmmessages:CreateControlChannel",
      "ssmmessages:CreateDataChannel",
      "ssmmessages:OpenControlChannel",
      "ssmmessages:OpenDataChannel",
    ]
    resources = ["*"]
  }
}

resource "aws_iam_role_policy" "web" {
  count = local.create_custom_ec2_iam ? 1 : 0

  name   = "${var.project_name}-web-inline"
  role   = aws_iam_role.web[0].id
  policy = data.aws_iam_policy_document.web_inline.json
}

resource "aws_iam_role_policy" "worker" {
  count = local.create_custom_ec2_iam ? 1 : 0

  name   = "${var.project_name}-worker-inline"
  role   = aws_iam_role.worker[0].id
  policy = data.aws_iam_policy_document.worker_inline.json
}

resource "aws_iam_role_policy_attachment" "web_ssm" {
  count = local.create_custom_ec2_iam ? 1 : 0

  role       = aws_iam_role.web[0].name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy_attachment" "worker_ssm" {
  count = local.create_custom_ec2_iam ? 1 : 0

  role       = aws_iam_role.worker[0].name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "web" {
  count = local.create_custom_ec2_iam ? 1 : 0

  name = "${var.project_name}-web-profile"
  role = aws_iam_role.web[0].name
}

resource "aws_iam_instance_profile" "worker" {
  count = local.create_custom_ec2_iam ? 1 : 0

  name = "${var.project_name}-worker-profile"
  role = aws_iam_role.worker[0].name
}
