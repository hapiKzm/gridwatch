
data "aws_vpc" "selected" {
  default = true
}
resource "aws_security_group" "gridwatch_security" {
  name        = "gridwatch_security"
  description = "Allow SSH inbound traffic and all outbound traffic"
  vpc_id      = data.aws_vpc.selected.id

  tags = {
    Name = "gridwatch_security"
  }
}

resource "aws_vpc_security_group_ingress_rule" "gridwatch_security_ipv4" {
  security_group_id = aws_security_group.gridwatch_security.id
  cidr_ipv4         = var.ssh_allowed_cidr
  from_port         = 22
  ip_protocol       = "tcp"
  to_port           = 22
}

resource "aws_vpc_security_group_egress_rule" "allow_all_traffic_ipv4" {
  security_group_id = aws_security_group.gridwatch_security.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1" # semantically equivalent to all ports
}
