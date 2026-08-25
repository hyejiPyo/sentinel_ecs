variable "aws_region" {
    default = "ap-northeast-2"
}

variable "vpc_cidr" {
    default = "10.0.0.0/16"
}

variable "public1_subnet_cidr" {
    default = "10.0.1.0/24"
}

variable "public2_subnet_cidr"{
    default = "10.0.2.0/24"
}

variable "private1_subnet_cidr" {
    default = "10.0.3.0/24"
}
variable "private2_subnet_cidr" {
    default = "10.0.4.0/24"
}

variable "availability_zone" {
    default = "ap-northeast-2b"
}

variable "availability_zone_2" {
    default = "ap-northeast-2c"
}

variable "cluster_name" {
    default = "dev-eks"
}

variable "instance_type" {
    default = "t3.medium"
}