resource "aws_iam_role" "gridwatch_role" {
  name = "gridwatch_role"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Action = "sts:AssumeRole"
        Effect = "Allow"
        Sid    = ""
        Principal = {
          Service = "ec2.amazonaws.com"
        }
      },
    ]
  })
}

resource "aws_iam_role_policy_attachment" "read-only-access" {
  role       = aws_iam_role.gridwatch_role.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly"
}

resource "aws_iam_instance_profile" "gridwatch-profile" {
  name = aws_iam_role.gridwatch_role.name
  role = aws_iam_role.gridwatch_role.name
}

moved {
  from = aws_iam_role_policy_attachment.test-attach
  to   = aws_iam_role_policy_attachment.read-only-access
}