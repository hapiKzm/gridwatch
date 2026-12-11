resource "aws_ecr_repository" "gridwatch" {
  for_each             = toset(["alert", "notifier", "ingest"])
  name                 = "gridwatch-${each.key}"
  image_tag_mutability = "IMMUTABLE"

  image_scanning_configuration {
    scan_on_push = true
  }
}
