variable "aws_region" {
  type        = string
  description = "AWS region for all resources. AWS Academy allows only us-east-1 and us-west-2."
  default     = "us-east-1"
}

variable "aws_profile" {
  type        = string
  description = "Named profile in ~/.aws/credentials (e.g. academy). Leave empty to use the default credential chain or AWS_PROFILE."
  default     = ""
}

variable "existing_ec2_instance_profile_name" {
  type        = string
  description = <<-EOT
    If non-empty, Terraform does NOT create IAM roles, inline policies, or instance profiles
    (AWS Academy / Vocareum often denies iam:CreateRole). Set this to the EC2 instance profile
    name your lab allows (see Academy/Vocareum instructions or the EC2 launch wizard).
    The same profile is attached to web and worker instances — it must allow S3, SQS, SSM, etc.
  EOT
  default     = ""
}

variable "project_name" {
  type        = string
  description = "Short name used in resource names (lowercase, no spaces)."
  default     = "pdf-rag"
}

variable "environment" {
  type        = string
  description = "Deployment label for tagging."
  default     = "ass2"
}

variable "vpc_cidr" {
  type        = string
  description = "CIDR for the VPC."
  default     = "10.0.0.0/16"
}

variable "public_subnet_cidrs" {
  type        = list(string)
  description = "One public subnet per AZ (used by ALB, NAT, IGW routes)."
  default     = ["10.0.1.0/24", "10.0.2.0/24"]
}

variable "private_subnet_cidrs" {
  type        = list(string)
  description = "One private subnet per AZ (web, workers, RDS)."
  default     = ["10.0.11.0/24", "10.0.12.0/24"]
}

variable "instance_type_web" {
  type    = string
  default = "t3.small"
}

variable "instance_type_worker" {
  type    = string
  default = "t3.small"
}

variable "db_instance_class" {
  type        = string
  description = "RDS instance class (Learner Lab has service limits—pick accordingly)."
  default     = "db.t3.micro"
}

variable "db_allocated_storage" {
  type    = number
  default = 20
}

variable "db_name" {
  type    = string
  default = "pdf_rag"
}

variable "db_username" {
  type    = string
  default = "pdfadmin"
}

variable "web_asg_desired" {
  type        = number
  description = "Desired web instances behind the ALB (assignment allows 1)."
  default     = 1
}

variable "web_asg_max" {
  type    = number
  default = 2
}

variable "alb_ingress_cidr_blocks" {
  type        = list(string)
  description = "CIDRs allowed to reach the ALB on port 80. Use your IP for tighter control."
  default     = ["0.0.0.0/0"]
}

variable "ssh_ingress_cidr_blocks" {
  type        = list(string)
  description = "Optional SSH from these CIDs to web/worker instances (empty list disables inbound SSH)."
  default     = []
}
