# AWS Academy — profile block in ~/.aws/credentials
aws_profile = "academy"

# Academy allows only us-east-1 and us-west-2 (see README).
aws_region = "us-east-1"

# Vocareum / Academy: use the lab instance profile (see `aws iam list-instance-profiles`).
existing_ec2_instance_profile_name = "LabInstanceProfile"

# project_name = "pdf-rag"

# Instance sizes (respect Learner Lab limits)
# instance_type_web    = "t3.small"
# instance_type_worker = "t3.small"
# db_instance_class    = "db.t3.micro"

# Web ASG
# web_asg_desired = 1
# web_asg_max     = 2

# Lock ALB to your IP (example)
# alb_ingress_cidr_blocks = ["203.0.113.10/32"]

# Optional SSH to web/worker ENIs (otherwise use SSM Session Manager only)
# ssh_ingress_cidr_blocks = ["203.0.113.10/32"]
