# Finance Tracker - Terraform Infrastructure

Esta estrutura Terraform provisiona toda a infraestrutura necessária para executar o Finance Tracker na AWS com Auto Scaling Group e Application Load Balancer.

## 📁 Estrutura de Arquivos

```
terraform/
├── main.tf              # Recursos principais (ALB, ASG, Launch Template, etc)
├── variables.tf         # Declaração de variáveis
├── outputs.tf           # Outputs do Terraform
├── user-data.sh         # Script de inicialização das instâncias EC2
├── .gitignore          # Arquivos ignorados pelo Git
├── README.md           # Esta documentação
└── prod/
    ├── terraform.tfvars  # Valores das variáveis para produção
    └── backend.tfvars    # Configuração do backend S3
```

## 🏗️ Recursos Criados

### Networking
- **Security Group ALB**: Permite tráfego HTTP/HTTPS da internet
- **Security Group App**: Permite tráfego apenas do ALB na porta 8080

### Compute
- **Launch Template**: Template para criar instâncias EC2
- **Auto Scaling Group**: Gerencia 2-6 instâncias (configurável)
- **Auto Scaling Policies**: Scale up/down baseado em CPU

### Load Balancing
- **Application Load Balancer**: Distribui tráfego entre instâncias
- **Target Group**: Agrupa instâncias com health check em `/health`
- **ALB Listener**: Escuta na porta 80 (HTTP)

### IAM
- **IAM Role**: Permite que EC2 assuma credenciais
- **IAM Policy**: Permissões para ler binários do S3
- **Instance Profile**: Anexa role às instâncias

### Monitoring
- **CloudWatch Alarms**: Monitoramento de CPU alta/baixa
- **Auto Scaling Metrics**: Métricas do ASG habilitadas

## 📋 Pré-requisitos

### 1. Criar Bucket S3 para Estado do Terraform

```bash
# Criar bucket
aws s3 mb s3://finance-tracker-terraform-state --region us-east-1

# Habilitar versionamento
aws s3api put-bucket-versioning \
  --bucket finance-tracker-terraform-state \
  --versioning-configuration Status=Enabled

# Habilitar encriptação
aws s3api put-bucket-encryption \
  --bucket finance-tracker-terraform-state \
  --server-side-encryption-configuration '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'
```

### 2. Criar Tabela DynamoDB para Lock

```bash
aws dynamodb create-table \
  --table-name finance-tracker-terraform-locks \
  --attribute-definitions AttributeName=LockID,AttributeType=S \
  --key-schema AttributeName=LockID,KeyType=HASH \
  --billing-mode PAY_PER_REQUEST \
  --region us-east-1
```

### 3. Criar Bucket S3 para Binários da Aplicação

```bash
aws s3 mb s3://finance-tracker-releases --region us-east-1
```

### 4. Obter IDs dos Recursos de Rede

Você precisa ter uma VPC com subnets públicas e privadas. Obtenha os IDs:

```bash
# Listar VPCs
aws ec2 describe-vpcs --query 'Vpcs[*].[VpcId,Tags[?Key==`Name`].Value|[0]]' --output table

# Listar Subnets
aws ec2 describe-subnets --query 'Subnets[*].[SubnetId,AvailabilityZone,Tags[?Key==`Name`].Value|[0],MapPublicIpOnLaunch]' --output table
```

### 5. Obter AMI ID do Amazon Linux 2023

```bash
aws ec2 describe-images \
  --owners amazon \
  --filters "Name=name,Values=al2023-ami-2023*-x86_64" \
  --query 'sort_by(Images, &CreationDate)[-1].ImageId' \
  --output text
```

## ⚙️ Configuração

### 1. Editar `prod/terraform.tfvars`

Preencha os valores reais:

```hcl
vpc_id = "vpc-xxxxxxxxxxxxxxxxx"  # Seu VPC ID

public_subnet_ids = [
  "subnet-xxxxxxxxxxxxxxxxx",  # Subnet pública 1
  "subnet-yyyyyyyyyyyyyyyyy",  # Subnet pública 2
]

private_subnet_ids = [
  "subnet-zzzzzzzzzzzzzzzzz",  # Subnet privada 1
  "subnet-wwwwwwwwwwwwwwwww",  # Subnet privada 2
]

ami_id = "ami-0c02fb55b7b5b1ea1"  # AMI do Amazon Linux 2023

database_url = "postgres://usuario:senha@host:5432/db?sslmode=require"
```

### 2. Editar `prod/backend.tfvars` (opcional)

Se quiser usar nomes diferentes para bucket/tabela.

## 🚀 Execução

### Inicializar Terraform

```bash
cd terraform
terraform init -backend-config=prod/backend.tfvars
```

### Planejar Mudanças

```bash
terraform plan -var-file=prod/terraform.tfvars
```

### Aplicar Infraestrutura

```bash
terraform apply -var-file=prod/terraform.tfvars
```

### Verificar Outputs

```bash
terraform output
```

Você receberá o DNS do Load Balancer:

```
alb_dns_name = "finance-tracker-alb-123456789.us-east-1.elb.amazonaws.com"
```

## 🧪 Testar a Aplicação

Após o deploy, teste o health check:

```bash
ALB_DNS=$(terraform output -raw alb_dns_name)
curl http://$ALB_DNS/health
```

Resposta esperada:
```json
{"status":"ok"}
```

## 🔄 Atualização da Aplicação

Quando o GitHub Actions fizer deploy de uma nova versão:

1. O pipeline cria nova versão do Launch Template
2. O ASG automaticamente faz rolling update
3. Instâncias antigas são substituídas gradualmente

**Nota**: O Terraform não gerencia as versões do Launch Template criadas pelo CI/CD. O estado inicial é criado pelo Terraform, mas as atualizações são feitas pelo GitHub Actions.

## 🗑️ Destruir Infraestrutura

```bash
terraform destroy -var-file=prod/terraform.tfvars
```

## 📊 Monitoramento

- **CloudWatch Logs**: Logs das instâncias EC2
- **CloudWatch Metrics**: CPU, Rede, Disco
- **Target Group Health**: Status das instâncias no ALB
- **Auto Scaling Activity**: Histórico de scale up/down

## 🔐 Segurança

- ✅ Security Groups com least privilege
- ✅ IMDSv2 obrigatório nas instâncias
- ✅ IAM Roles com permissões mínimas
- ✅ Database credentials como variável sensível
- ✅ Encriptação do Terraform State no S3
- ✅ Lock de estado com DynamoDB

## 💰 Estimativa de Custos (us-east-1)

Com configuração padrão (2 instâncias t3.micro):

- **EC2**: ~$15/mês (2x t3.micro)
- **ALB**: ~$20/mês
- **Data Transfer**: Variável
- **S3**: <$1/mês
- **Total aproximado**: ~$36/mês

## 🔧 Troubleshooting

### Instâncias não ficam healthy

```bash
# Verificar logs do user-data
aws ssm start-session --target i-xxxxxxxxx
sudo journalctl -u finance-tracker -f
```

### Auto Scaling não está funcionando

```bash
# Verificar atividades do ASG
aws autoscaling describe-scaling-activities \
  --auto-scaling-group-name finance-tracker-asg \
  --max-records 10
```

### Terraform state lock

```bash
# Forçar desbloqueio (cuidado!)
terraform force-unlock <LOCK_ID>
```

## 📚 Próximos Passos

- [ ] Adicionar HTTPS com ACM Certificate
- [ ] Configurar Route53 para DNS customizado
- [ ] Adicionar WAF para proteção
- [ ] Configurar CloudWatch Dashboards
- [ ] Implementar backup automatizado do RDS
- [ ] Adicionar ambientes de staging/dev
