provider "aws" {
    region = var.aws_region
}

resource "aws_vpc" "main" {
    cidr_block = var.vpc_cidr
    enable_dns_support = true
    enable_dns_hostnames = true
    tags = { Name = "cicd-vpc" }
}

resource "aws_subnet" "public" {
    vpc_id = aws_vpc.main.id
    cidr_block = var.public_subnet_cidr
    availability_zone = var.availability_zone
    map_public_ip_on_launch = true
    tags = { Name = "Jenkins-CI-Public-Subnet" }
}

resource "aws_subnet" "private_test" {
    vpc_id = aws_vpc.main.id
    cidr_block = var.private_subnet_test_cidr
    availability_zone = var.availability_zone
    tags = { Name = "Jenkins-CI-Private-Test-Subnet" }
}

resource "aws_subnet" "private_prod" {
    vpc_id = aws_vpc.main.id
    cidr_block = var.private_subnet_prod_cidr
    availability_zone = var.availability_zone
    tags = { Name = "Jenkins-CI-Private-Prod-Subnet" }
}

resource "aws_internet_gateway" "igw" {
    vpc_id = aws_vpc.main.id
    tags = { Name = "Jenkins-CI-IGW" }
}

resource "aws_route_table" "public" {
    vpc_id = aws_vpc.main.id
    route {
        cidr_block = "0.0.0.0/0"
        gateway_id = aws_internet_gateway.igw.id
    }
    tags = { Name = "Jenkins-CI-Public-Route" }
}

resource "aws_route_table_association" "public_assoc" {
    subnet_id = aws_subnet.public.id
    route_table_id = aws_route_table.public.id
}

resource "aws_security_group" "jenkins_sg" {
    name = "jenkins-sg"
    description = "Allow SSH and HTTP"
    vpc_id = aws_vpc.main.id

    ingress {
        from_port = 22
        to_port = 22
        protocol = "tcp"
        cidr_blocks = ["0.0.0.0/0"]
    }
    ingress {
        from_port = 8080
        to_port = 8080
        protocol = "tcp"
        cidr_blocks = ["0.0.0.0/0"]
    }
    ingress {
        from_port = 50000
        to_port = 50000
        protocol = "tcp"
        cidr_blocks = [aws_subnet.private_test.cidr_block, aws_subnet.private_prod.cidr_block]
    }
    egress {
        from_port = 0
        to_port = 0
        protocol = "-1"
        cidr_blocks = ["0.0.0.0/0"]
    }
}

resource "aws_security_group" "build_agent_sg" {
    name = "build-agent-sg"
    description = "Allow SSH and Jenkins agent port from Jenkins server"
    vpc_id = aws_vpc.main.id

    ingress {
        from_port = 22
        to_port = 22
        protocol = "tcp"
        security_groups = [aws_security_group.jenkins_sg.id]
    }
    ingress {
        from_port = 50000
        to_port = 50000
        protocol = "tcp"
        security_groups = [aws_security_group.jenkins_sg.id]
    }
    egress {
        from_port = 0
        to_port = 0
        protocol = "-1"
        cidr_blocks = ["0.0.0.0/0"]
    }
}

resource "aws_instance" "jenkins" {
    count = var.create_jenkins_instance ? 1 : 0
    ami = data.aws_ssm_parameter.amazon_linux_2.value
    instance_type = var.instance_type
    subnet_id = aws_subnet.public.id
    vpc_security_group_ids = [aws_security_group.jenkins_sg.id]
    associate_public_ip_address = false
    key_name = var.key_name

    tags = { Name = "Jenkins-CI-Server" }
    user_data = <<-EOF
        #!/bin/bash
        yum update -y
        amazon-linux-extras install epel -y
        yum install -y java docker wget

        systemctl enable docker
        systemctl start docker
        usermod -aG docker ec2-user

        wget -O /etc/yum.repos.d/jenkins.repo https://pkg.jenkins.io/redhat-stable/jenkins.repo
        rpm --import https://pkg.jenkins.io/redhat-stable/jenkins.io-2023.key

        yum install -y jenkins
        systemctl daemon-reexec
        systemctl enable jenkins
        systemctl start jenkins
    EOF
}

# jenkinc (CI) public+eip
resource "aws_eip" "jenkins_eip" {
    count = var.create_jenkins_instance ? 1:0
    instance = aws_instance.jenkins[count.index].id
    depends_on = [aws_internet_gateway.igw]
}
resource "aws_instance" "jenkins_cd" {
    ami = data.aws_ssm_parameter.amazon_linux_2.value
    instance_type = var.instance_type
    subnet_id = aws_subnet.private_prod.id
    vpc_security_group_ids = [aws_security_group.build_agent_sg.id] // 필요시 별도 SG 생성
    associate_public_ip_address = false
    key_name = var.key_name

    tags = { Name = "Jenkins-CD-Server" }
    user_data = <<-EOF
        #!/bin/bash
        yum update -y
        amazon-linux-extras install epel -y
        yum install -y java docker wget

        systemctl enable docker
        systemctl start docker
        usermod -aG docker ec2-user

        wget -O /etc/yum.repos.d/jenkins.repo https://pkg.jenkins.io/redhat-stable/jenkins.repo
        rpm --import https://pkg.jenkins.io/redhat-stable/jenkins.io-2023.key

        yum install -y jenkins
        systemctl daemon-reexec
        systemctl enable jenkins
        systemctl start jenkins
    EOF
}
# jenkins agent public
resource "aws_instance" "build_agent" {
    ami = data.aws_ssm_parameter.amazon_linux_2.value
    instance_type = var.instance_type
    subnet_id = aws_subnet.public.id // 퍼블릭 서브넷으로 변경
    vpc_security_group_ids = [aws_security_group.build_agent_sg.id]
    associate_public_ip_address = true // 퍼블릭 IP 할당
    key_name = var.key_name

    tags = { Name = "Jenkins-Build-Agent" }
    user_data = <<-EOF
        #!/bin/bash
        yum update -y
        amazon-linux-extras install epel -y
        yum install -y java docker

        systemctl enable docker
        systemctl start docker
        usermod -aG docker ec2-user

        # Jenkins agent 설치 및 설정 스크립트 작성 필요

        # kubectl 설치
        curl -LO "https://dl.k8s.io/release/$(curl -L -s https://dl.k8s.io/release/stable.txt)/bin/linux/amd64/kubectl"
        install -o root -g root -m 0755 kubectl /usr/local/bin/kubectl
    EOF
}

resource "aws_instance" "prod_server" {
    ami = data.aws_ssm_parameter.amazon_linux_2.value
    instance_type = var.instance_type
    subnet_id = aws_subnet.private_prod.id
    vpc_security_group_ids = [aws_security_group.build_agent_sg.id] // 필요시 별도 SG 생성
    associate_public_ip_address = false
    key_name = var.key_name

    tags = { Name = "Prod-Server" }
    user_data = <<-EOF
        #!/bin/bash
        yum update -y
        # 운영 서비스 실행 스크립트 추가
    EOF
}

resource "aws_instance" "prometheus" {
    ami = data.aws_ssm_parameter.amazon_linux_2.value
    instance_type = var.instance_type
    subnet_id = aws_subnet.private_test.id
    vpc_security_group_ids = [aws_security_group.prometheus_sg.id]
    associate_public_ip_address = false
    key_name = var.key_name

    tags = { Name = "Prometheus-Server" }
    user_data = <<-EOF
        #!/bin/bash
        yum update -y
        wget https://github.com/prometheus/prometheus/releases/download/v2.52.0/prometheus-2.52.0.linux-amd64.tar.gz
        tar xvf prometheus-2.52.0.linux-amd64.tar.gz
        mv prometheus-2.52.0.linux-amd64 /opt/prometheus
        useradd --no-create-home --shell /bin/false prometheus
        chown -R prometheus:prometheus /opt/prometheus
        # Prometheus 실행 스크립트 추가 필요
    EOF
}

resource "aws_security_group" "prometheus_sg" {
    name = "prometheus-sg"
    description = "Prometheus monitoring server SG"
    vpc_id = aws_vpc.main.id

    ingress {
        from_port = 9090
        to_port = 9090
        protocol = "tcp"
        cidr_blocks = ["10.0.0.0/16"]
    }
    egress {
        from_port = 0
        to_port = 0
        protocol = "-1"
        cidr_blocks = ["0.0.0.0/0"]
    }
}

resource "aws_ecr_repository" "devsecops" {
    name = "devsecops-repo"
    image_tag_mutability = "MUTABLE"
    tags = { Name = "DevSecOps-ECR" }
}