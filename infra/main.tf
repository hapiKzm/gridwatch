terraform {
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = "eu-north-1"
}
resource "aws_s3_bucket" "test" {
  bucket = "exampel-bucket-1-gridwatch-first"
}