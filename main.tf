terraform {
	required_providers {
		aws = {
			source  = "hashicorp/aws"
			version = "~> 5.0"
		}
	}
}

provider "aws" {
	region = var.aws_region
}

resource "aws_vpc" "main" {
	cidr_block           = var.vpc_cidr
	enable_dns_support   = true
	enable_dns_hostnames = true

	tags = { Name = "${var.cluster_name}-vpc" }
}

resource "aws_internet_gateway" "main" {
	vpc_id = aws_vpc.main.id

	tags = { Name = "${var.cluster_name}-igw" }
}

resource "aws_subnet" "public1" {
	vpc_id                  = aws_vpc.main.id
	cidr_block              = var.public1_subnet_cidr
	availability_zone       = var.availability_zone
	map_public_ip_on_launch = true

	tags = {
		Name                         = "${var.cluster_name}-public-1"
		"kubernetes.io/role/elb"    = "1"
	}
}

resource "aws_subnet" "public2" {
	vpc_id                  = aws_vpc.main.id
	cidr_block              = var.public2_subnet_cidr
	availability_zone       = var.availability_zone_2
	map_public_ip_on_launch = true

	tags = {
		Name                         = "${var.cluster_name}-public-2"
		"kubernetes.io/role/elb"    = "1"
	}
}

resource "aws_subnet" "private1" {
	vpc_id            = aws_vpc.main.id
	cidr_block        = var.private1_subnet_cidr
	availability_zone = var.availability_zone

	tags = {
		Name                                  = "${var.cluster_name}-private-1"
		"kubernetes.io/role/internal-elb"     = "1"
	}
}

resource "aws_subnet" "private2" {
	vpc_id            = aws_vpc.main.id
	cidr_block        = var.private2_subnet_cidr
	availability_zone = var.availability_zone_2

	tags = {
		Name                                  = "${var.cluster_name}-private-2"
		"kubernetes.io/role/internal-elb"     = "1"
	}
}

resource "aws_route_table" "public" {
	vpc_id = aws_vpc.main.id

	route {
		cidr_block = "0.0.0.0/0"
		gateway_id = aws_internet_gateway.main.id
	}

	tags = { Name = "${var.cluster_name}-public-route" }
}

resource "aws_route_table_association" "public1" {
	subnet_id      = aws_subnet.public1.id
	route_table_id = aws_route_table.public.id
}

resource "aws_route_table_association" "public2" {
	subnet_id      = aws_subnet.public2.id
	route_table_id = aws_route_table.public.id
}

resource "aws_eip" "nat" {
	domain = "vpc"
}

resource "aws_nat_gateway" "main" {
	allocation_id = aws_eip.nat.id
	subnet_id     = aws_subnet.public1.id

	depends_on = [aws_internet_gateway.main]
}

resource "aws_route_table" "private" {
	vpc_id = aws_vpc.main.id

	route {
		cidr_block     = "0.0.0.0/0"
		nat_gateway_id = aws_nat_gateway.main.id
	}

	tags = { Name = "${var.cluster_name}-private-route" }
}

resource "aws_route_table_association" "private1" {
	subnet_id      = aws_subnet.private1.id
	route_table_id = aws_route_table.private.id
}

resource "aws_route_table_association" "private2" {
	subnet_id      = aws_subnet.private2.id
	route_table_id = aws_route_table.private.id
}

resource "aws_iam_role" "cluster" {
	name = "${var.cluster_name}-cluster-role"

	assume_role_policy = jsonencode({
		Version = "2012-10-17"
		Statement = [{
			Effect = "Allow"
			Principal = { Service = "eks.amazonaws.com" }
			Action = "sts:AssumeRole"
		}]
	})
}

resource "aws_iam_role_policy_attachment" "cluster" {
	role       = aws_iam_role.cluster.name
	policy_arn = "arn:aws:iam::aws:policy/AmazonEKSClusterPolicy"
}

resource "aws_security_group" "cluster" {
	name        = "${var.cluster_name}-cluster-sg"
	description = "EKS cluster communication"
	vpc_id      = aws_vpc.main.id

	ingress {
		from_port   = 0
		to_port     = 0
		protocol    = "-1"
		cidr_blocks = [var.vpc_cidr]
	}

	egress {
		from_port   = 0
		to_port     = 0
		protocol    = "-1"
		cidr_blocks = ["0.0.0.0/0"]
	}
}

resource "aws_eks_cluster" "main" {
	name     = var.cluster_name
	role_arn = aws_iam_role.cluster.arn

	vpc_config {
		subnet_ids              = [aws_subnet.private1.id, aws_subnet.private2.id]
		security_group_ids      = [aws_security_group.cluster.id]
		endpoint_private_access = true
		endpoint_public_access  = true
	}

	depends_on = [aws_iam_role_policy_attachment.cluster]
}

resource "aws_iam_role" "fargate" {
	name = "${var.cluster_name}-fargate-role"

	assume_role_policy = jsonencode({
		Version = "2012-10-17"
		Statement = [{
			Effect = "Allow"
			Principal = { Service = "eks-fargate-pods.amazonaws.com" }
			Action = "sts:AssumeRole"
		}]
	})
}

resource "aws_iam_role_policy_attachment" "fargate" {
	role       = aws_iam_role.fargate.name
	policy_arn = "arn:aws:iam::aws:policy/AmazonEKSFargatePodExecutionRolePolicy"
}

resource "aws_eks_fargate_profile" "default" {
	cluster_name           = aws_eks_cluster.main.name
	fargate_profile_name   = "default"
	pod_execution_role_arn = aws_iam_role.fargate.arn
	subnet_ids             = [aws_subnet.private1.id, aws_subnet.private2.id]

	selector {
		namespace = "default"
	}

	depends_on = [aws_iam_role_policy_attachment.fargate]
}

resource "aws_iam_role" "node" {
	name = "${var.cluster_name}-node-role"

	assume_role_policy = jsonencode({
		Version = "2012-10-17"
		Statement = [{
			Effect = "Allow"
			Principal = { Service = "ec2.amazonaws.com" }
			Action = "sts:AssumeRole"
		}]
	})
}

resource "aws_iam_role_policy_attachment" "node" {
	for_each = toset([
		"arn:aws:iam::aws:policy/AmazonEKSWorkerNodePolicy",
		"arn:aws:iam::aws:policy/AmazonEKS_CNI_Policy",
		"arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly",
	])

	role       = aws_iam_role.node.name
	policy_arn = each.value
}

resource "aws_eks_node_group" "main" {
	cluster_name    = aws_eks_cluster.main.name
	node_group_name = "${var.cluster_name}-node-group"
	node_role_arn   = aws_iam_role.node.arn
	subnet_ids      = [aws_subnet.private1.id, aws_subnet.private2.id]
	instance_types  = [var.instance_type]

	scaling_config {
		desired_size = 1
		min_size     = 1
		max_size     = 1
	}

	depends_on = [aws_iam_role_policy_attachment.node]
}
