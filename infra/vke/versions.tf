terraform {
  required_version = ">= 1.6.0"
  required_providers {
    vultr = {
      source  = "vultr/vultr"
      version = "~> 2.23"
    }
  }
}

provider "vultr" {
  # API key comes from the VULTR_API_KEY environment variable. Never put it in a file.
  rate_limit  = 700
  retry_limit = 3
}
