data "aws_ami" "gridwatch_ec2" {
  most_recent = true
  owners      = ["amazon"]
  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }
}

resource "aws_instance" "gridwatch" {
  ami                         = data.aws_ami.gridwatch_ec2.id
  key_name                    = aws_key_pair.gridwatch_aws_ssh_key.key_name
  iam_instance_profile        = aws_iam_instance_profile.gridwatch-profile.name
  vpc_security_group_ids      = [aws_security_group.gridwatch_security.id]
  instance_type               = "c7i-flex.large"
  user_data                   = file("${path.module}/user-data.sh")
  user_data_replace_on_change = true
  associate_public_ip_address = true
  subnet_id                   = "subnet-01eca6335dea3f87b"
}

