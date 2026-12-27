output "repository_urls" {
  value = {
    for service, repository in aws_ecr_repository.gridwatch :
    service => repository.repository_url
  }
}

output "ec2_public_ip" {
  value = aws_instance.gridwatch.public_ip
}