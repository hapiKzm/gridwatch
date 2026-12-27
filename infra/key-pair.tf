resource "aws_key_pair" "gridwatch_aws_ssh_key" {
  key_name   = "gridwatch_aws_ssh_key"
  public_key = file("${path.module}/keys/gridwatch-ec2.pub")
}