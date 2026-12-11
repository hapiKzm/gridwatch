output "repository_urls" {
  value = {
    for service, repository in aws_ecr_repository.gridwatch :
    service => repository.repository_url
  }
}