# Finance Tracker - Terraform Infrastructure V2

Esta estrutura Terraform provisiona toda a infraestrutura necessária para executar o Finance Tracker na AWS com Auto Scaling Group e Application Load Balancer.

**Versão:** V2 - Todos os recursos criados com sufixo `-v2` para coexistir com infraestrutura legada.

## 📁 Estrutura de Arquivos

```
terraform/
├── main.tf              # Recursos principais (ALB, ASG, Launch Template, IAM)
├── variables.tf         # Declaração de variáveis
├── outputs.tf           # Outputs do Terraform
├── user-data.sh         # Script de inicialização (usado pelo CI/CD)
├── .gitignore          # Arquivos ignorados pelo Git
├── terraform.tfstate    # Estado local do Terraform (não commitado)
├── README.md           # Esta documentação
└── prod/
    └── terraform.tfvars  # Valores das variáveis para produção
```

**Nota:** Este projeto usa **backend local** (state file armazenado localmente), não S3/DynamoDB.

## 🏗️ Recursos Criados

### Networking
- **Security Group ALB** (`finance-tracker-load-balancer-sg-v2`): Permite tráfego HTTP (porta 80) da internet
- **Security Group Rule**: Regra de ingress no SG da EC2 para aceitar tráfego do ALB na porta 8080
  - **Nota:** O Security Group das EC2 instances **não é criado** pelo Terraform, deve ser fornecido via variável `ec2_security_group_id`

### Compute
- **Launch Template** (`finance-tracker-launch-template-v2`): Template para criar instâncias EC2
  - IMDSv2 obrigatório (`http_tokens = "required"`)
  - IP público habilitado (para acesso SSM via Internet Gateway)
  - Monitoring detalhado habilitado
- **Auto Scaling Group** (`finance-tracker-auto-scaling-v2`): Gerencia 1-3 instâncias (configurável)
  - Health Check Type: ELB
  - Health Check Grace Period: 300 segundos
  - Instance Refresh com rolling update (50% min healthy)

### Load Balancing
- **Application Load Balancer** (`finance-tracker-load-balancer-v2`): Distribui tráfego entre instâncias
- **Target Group** (`finance-tracker-target-group-v2`): Agrupa instâncias com health check em `/health:8080`
  - Healthy threshold: 2
  - Unhealthy threshold: 3
  - Timeout: 5s / Interval: 30s
  - Deregistration delay: 30s
- **ALB Listener**: Escuta na porta 80 (HTTP) e encaminha para Target Group na porta 8080

### IAM
- **IAM Role** (`finance-tracker-ec2-role-v2`): Permite que EC2 assuma credenciais
- **IAM Policy Inline**: Permissões para acessar S3 bucket `finance-tracker-releases` (Put, Get, List, Delete)
- **IAM Policy Attachment**: AWS Managed Policy `AmazonSSMManagedInstanceCore` para Systems Manager
- **Instance Profile** (`finance-tracker-instance-profile-v2`): Anexa role às instâncias

### Gerenciamento Remoto
- **AWS Systems Manager (SSM)**: Acesso às instâncias EC2 via Session Manager (sem necessidade de SSH/bastion)


## 📋 Pré-requisitos

### 1. Criar Bucket S3 para Binários da Aplicação

```bash
aws s3 mb s3://finance-tracker-releases --region us-east-1
```

### 2. Obter IDs dos Recursos de Rede

Você precisa ter uma VPC com subnets. Obtenha os IDs:

```bash
# Listar VPCs
aws ec2 describe-vpcs --query 'Vpcs[*].[VpcId,Tags[?Key==`Name`].Value|[0],IsDefault]' --output table

# Listar Subnets (com informação de IP público)
aws ec2 describe-subnets \
  --query 'Subnets[*].[SubnetId,AvailabilityZone,CidrBlock,MapPublicIpOnLaunch,Tags[?Key==`Name`].Value|[0]]' \
  --output table
```

**Nota:** Esta configuração usa **subnets públicas** (com Internet Gateway) para permitir acesso ao Systems Manager sem VPC Endpoints ou NAT Gateway.

### 3. Criar ou Identificar Security Group para EC2

O Terraform **não cria** o Security Group das instâncias EC2, você precisa fornecer um existente:

```bash
# Listar Security Groups
aws ec2 describe-security-groups \
  --query 'SecurityGroups[*].[GroupId,GroupName,Description]' \
  --output table
```

O Security Group deve permitir:
- **Egress:** Todo tráfego de saída (para baixar binários do S3, acessar internet, etc.)
- **Ingress:** Será adicionada automaticamente regra para aceitar tráfego do ALB na porta 8080

### 4. Obter AMI ID do Amazon Linux 2023

```bash
aws ec2 describe-images \
  --owners amazon \
  --filters "Name=name,Values=al2023-ami-2023*-x86_64" \
  --query 'sort_by(Images, &CreationDate)[-1].[ImageId,Name,CreationDate]' \
  --output table
```


## ⚙️ Configuração

### Editar `prod/terraform.tfvars`

Preencha os valores reais da sua infraestrutura AWS:

```hcl
# Região AWS
aws_region = "us-east-1"

# VPC ID (pode ser a VPC default ou uma customizada)
vpc_id = "vpc-xxxxxxxxxxxxxxxxx"

# Lista de Subnet IDs (mínimo 2 em AZs diferentes)
# Devem ser subnets PÚBLICAS (com Internet Gateway) para SSM funcionar
subnet_ids = [
  "subnet-xxxxxxxxxxxxxxxxx",  # us-east-1a
  "subnet-yyyyyyyyyyyyyyyyy",  # us-east-1b
  "subnet-zzzzzzzzzzzzzzzzz",  # us-east-1c (opcional)
  # ... adicione mais conforme necessário
]

# AMI do Amazon Linux 2023 (obtenha a mais recente)
ami_id = "ami-0cae6d6fe6048ca2c"

# Tipo de instância EC2
instance_type = "t3.micro"

# Security Group ID existente para as instâncias EC2
ec2_security_group_id = "sg-xxxxxxxxxxxxxxxxx"

# Configurações do Auto Scaling Group
asg_min_size         = 1  # Mínimo de instâncias
asg_max_size         = 3  # Máximo de instâncias
asg_desired_capacity = 1  # Capacidade desejada inicial
```

**Importante:**
- `subnet_ids`: Use **subnets públicas** (MapPublicIpOnLaunch=true) para evitar custos com NAT Gateway/VPC Endpoints
- `ec2_security_group_id`: SG existente que permite egress. O Terraform adiciona regra de ingress do ALB automaticamente


## 🚀 Execução

### Inicializar Terraform

```bash
cd terraform
terraform init
```

**Nota:** Não é necessário `-backend-config` pois o backend é local.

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

Outputs disponíveis:
```
alb_dns_name               = "finance-tracker-load-balancer-v2-123456789.us-east-1.elb.amazonaws.com"
alb_arn                    = "arn:aws:elasticloadbalancing:us-east-1:..."
target_group_arn           = "arn:aws:elasticloadbalancing:us-east-1:..."
autoscaling_group_name     = "finance-tracker-auto-scaling-v2"
launch_template_id         = "lt-xxxxxxxxxxxxxxxxx"
launch_template_name       = "finance-tracker-launch-template-v2"
security_group_alb_id      = "sg-xxxxxxxxxxxxxxxxx"
iam_role_arn              = "arn:aws:iam::xxxxxxxxxxxx:role/finance-tracker-ec2-role-v2"
iam_instance_profile_arn   = "arn:aws:iam::xxxxxxxxxxxx:instance-profile/finance-tracker-instance-profile-v2"
```


## 🧪 Testar a Aplicação

Após o deploy da aplicação via GitHub Actions, teste o health check:

```bash
# Obter DNS do ALB
ALB_DNS=$(terraform output -raw alb_dns_name)

# Testar health check
curl http://$ALB_DNS/health
```

Resposta esperada:
```json
{"status":"ok"}
```

**Nota:** Imediatamente após `terraform apply`, as instâncias estarão rodando mas **sem a aplicação** (Launch Template inicial não tem UserData). A aplicação é deployada pelo **GitHub Actions pipeline** que cria novas versões do Launch Template com o binário.

## 🔄 Atualização da Aplicação (CI/CD)

O ciclo de deploy funciona assim:

### 1. Terraform cria infraestrutura base
- Launch Template vazio (sem UserData)
- Auto Scaling Group com instâncias iniciais
- ALB e Target Group configurados

### 2. GitHub Actions faz o deploy
1. Compila aplicação Go
2. Faz upload do binário para S3 (`finance-tracker-releases`)
3. Cria **nova versão** do Launch Template com UserData que:
   - Baixa o binário do S3
   - Configura variáveis de ambiente (DATABASE_URL)
   - Inicia a aplicação como serviço systemd
4. Define a nova versão como `$Default`
5. Atualiza o Auto Scaling Group para usar nova versão
6. Dispara **Instance Refresh** com rolling update:
   - Substitui 50% das instâncias por vez
   - Aguarda health check passar antes de continuar
   - Rollback automático se health check falhar

### 3. Rolling Update (Zero Downtime)
```
Estado inicial: [Instância-v1, Instância-v1]
Refresh inicia: [Instância-v1, Instância-v2] (50% healthy)
Health OK:      [Instância-v2, Instância-v2] (100% healthy)
```

**Importante:** 
- O Terraform **não gerencia** as versões do Launch Template criadas pelo CI/CD
- O estado do Terraform só conhece a versão inicial
- Use `terraform apply` apenas para mudanças de infraestrutura (subnets, instance type, IAM, etc.)
- Use GitHub Actions para deploy de novas versões da aplicação


## 🗑️ Destruir Infraestrutura

```bash
terraform destroy -var-file=prod/terraform.tfvars
```

**Atenção:** Isso **não deleta** automaticamente:
- Versões do Launch Template criadas pelo CI/CD (apenas a versão inicial é deletada)
- Binários no bucket S3 `finance-tracker-releases`
- Logs do CloudWatch (se habilitados)

Para limpeza completa:

```bash
# Deletar todas as versões do Launch Template
aws ec2 describe-launch-template-versions \
  --launch-template-name finance-tracker-launch-template-v2 \
  --query 'LaunchTemplateVersions[?DefaultVersion==`false`].VersionNumber' \
  --output text | xargs -n1 -I {} aws ec2 delete-launch-template-versions \
  --launch-template-name finance-tracker-launch-template-v2 \
  --versions {}

# Esvaziar bucket S3
aws s3 rm s3://finance-tracker-releases --recursive
```

## 📊 Monitoramento

### CloudWatch
- **Métricas**: CPU, Rede, Disco das instâncias EC2
- **Detailed Monitoring**: Habilitado no Launch Template (métricas a cada 1 minuto)

### Target Group Health
```bash
# Verificar saúde das instâncias no Target Group
aws elbv2 describe-target-health \
  --target-group-arn $(terraform output -raw target_group_arn)
```

### Auto Scaling Activity
```bash
# Histórico de scale up/down
aws autoscaling describe-scaling-activities \
  --auto-scaling-group-name finance-tracker-auto-scaling-v2 \
  --max-records 10
```

### Instance Refresh Status
```bash
# Acompanhar progresso do rolling update
aws autoscaling describe-instance-refreshes \
  --auto-scaling-group-name finance-tracker-auto-scaling-v2 \
  --query 'InstanceRefreshes[0].[Status,StatusReason,PercentageComplete]' \
  --output table
```

### Systems Manager (SSM)
```bash
# Listar instâncias disponíveis via SSM
aws ssm describe-instance-information \
  --query 'InstanceInformationList[*].[InstanceId,PingStatus,PlatformName]' \
  --output table

# Conectar a uma instância (Session Manager)
aws ssm start-session --target i-xxxxxxxxxxxxxxxxx

# Dentro da sessão, verificar logs da aplicação:
sudo journalctl -u finance-tracker -f
```


## 🔐 Segurança

- ✅ **Security Groups**: Least privilege
  - ALB: Apenas porta 80 da internet
  - EC2: Apenas porta 8080 do ALB (regra criada automaticamente)
- ✅ **IMDSv2**: Obrigatório nas instâncias (`http_tokens = "required"`)
- ✅ **IAM Roles**: Permissões mínimas
  - S3: Acesso apenas ao bucket `finance-tracker-releases`
  - SSM: Managed policy `AmazonSSMManagedInstanceCore`
- ✅ **No SSH**: Acesso via Systems Manager Session Manager (sem chaves SSH, sem bastion)
- ✅ **Public IP**: Habilitado apenas para acesso SSM via Internet Gateway (sem custo adicional)
- ✅ **Terraform State**: Local (não exposto em S3 público)
- ⚠️ **Database credentials**: Armazenadas no AWS Secrets Manager com rotação automática (fora do escopo Terraform)
- ⚠️ **HTTP apenas**: Considere adicionar HTTPS com ACM Certificate em produção

## 💰 Estimativa de Custos (us-east-1)

Configuração atual (1 instância t3.micro, podendo escalar até 3):

| Recurso | Quantidade | Custo Mensal Estimado |
|---------|-----------|----------------------|
| **EC2 t3.micro** | 1-3 instâncias | $7.50 - $22.50 |
| **Application Load Balancer** | 1 | ~$16.20 |
| **ALB Data Processing** | Variável | ~$0.008/GB |
| **Data Transfer** | Variável | $0.09/GB (após 100GB grátis) |
| **S3 Storage** | < 1 GB | < $0.50 |
| **Detailed Monitoring** | 1-3 instâncias | $2.10 - $6.30 |
| **TOTAL** | - | **~$26 - $46/mês** |

**Notas:**
- ✅ **Sem custo** de NAT Gateway (~$32/mês economizados)
- ✅ **Sem custo** de VPC Endpoints (~$22/mês economizados)
- ✅ SSM Session Manager é gratuito
- ⚠️ Custos do RDS não incluídos (gerenciado separadamente)

**Otimizações possíveis:**
- Desabilitar detailed monitoring: -$2.10 a $6.30/mês
- Usar Savings Plans / Reserved Instances: -40% no custo do EC2


## 🔧 Troubleshooting

### Instâncias não ficam healthy no Target Group

```bash
# 1. Verificar se instâncias estão registradas
aws elbv2 describe-target-health \
  --target-group-arn $(terraform output -raw target_group_arn)

# 2. Conectar via SSM e verificar logs
aws ssm start-session --target i-xxxxxxxxxxxxxxxxx

# Dentro da instância:
sudo systemctl status finance-tracker
sudo journalctl -u finance-tracker -f
curl localhost:8080/health

# 3. Verificar se Security Group permite tráfego do ALB
aws ec2 describe-security-groups --group-ids sg-xxxxxxxxx
```

**Causas comuns:**
- Aplicação não foi deployada ainda (Launch Template sem UserData)
- Aplicação não está escutando na porta 8080
- Health check path `/health` não retorna 200
- DATABASE_URL incorreta ou banco inacessível

### SSM Session Manager não conecta

```bash
# Verificar se instância está registrada no SSM
aws ssm describe-instance-information \
  --filters "Key=InstanceIds,Values=i-xxxxxxxxxxxxxxxxx"
```

**Causas comuns:**
- IAM Instance Profile não está anexado (verificar no console EC2)
- Instância sem IP público ou sem rota para internet
- SSM Agent não instalado/rodando (Amazon Linux 2023 já vem com ele)

### Instance Refresh travado ou falhando

```bash
# Ver detalhes do refresh
aws autoscaling describe-instance-refreshes \
  --auto-scaling-group-name finance-tracker-auto-scaling-v2

# Cancelar refresh problemático
aws autoscaling cancel-instance-refresh \
  --auto-scaling-group-name finance-tracker-auto-scaling-v2
```

**Causas comuns:**
- Novas instâncias não passam health check (veja seção acima)
- Min healthy percentage muito alto (configurado em 50%)
- Timeout muito curto

### Terraform state lock (se usar backend remoto no futuro)

```bash
# Forçar desbloqueio (use com cuidado!)
terraform force-unlock <LOCK_ID>
```

### GitHub Actions pipeline falhando

**Erro:** "AccessDenied" ao criar Launch Template version
- **Solução:** Verificar permissões IAM do role `GitHubActionsDeployRole`

**Erro:** "User data is not base64 encoded"
- **Solução:** Pipeline já faz base64, não encode manualmente no user-data.sh

**Erro:** "No instances found for Auto Scaling Group"
- **Solução:** Aguardar health check grace period (300s) após primeiro deploy


## 📚 Arquitetura e Decisões de Design

### Por que IP Público está habilitado?

**Contexto:** Instâncias precisam acessar:
- AWS Systems Manager (para Session Manager)
- S3 para baixar binários da aplicação
- Internet para atualizações de pacotes

**Opções:**
1. ✅ **IP Público + Internet Gateway** (atual)
   - Custo: $0/mês
   - Simplicidade: Alta
   - Trade-off: Instâncias têm IP público (mas só aceitam tráfego do ALB via SG)

2. ❌ **NAT Gateway + Subnets Privadas**
   - Custo: ~$32/mês
   - Complexidade: Média
   - Vantagem: Instâncias 100% privadas

3. ❌ **VPC Endpoints**
   - Custo: ~$22/mês (3 endpoints: SSM, SSMMessages, EC2Messages)
   - Complexidade: Alta
   - Vantagem: Tráfego não sai da AWS

**Decisão:** Opção 1 foi escolhida para minimizar custos (~$54/mês economizados). Security Groups garantem que instâncias só aceitem tráfego do ALB.

### Por que não há Auto Scaling Policies?

Configuração atual tem ASG **estático** (1 min, 3 max, 1 desired). Para adicionar auto scaling dinâmico baseado em métricas:

```hcl
# Target Tracking Policy (recomendado)
resource "aws_autoscaling_policy" "cpu_tracking" {
  name                   = "finance-tracker-cpu-tracking-v2"
  autoscaling_group_name = aws_autoscaling_group.app.name
  policy_type            = "TargetTrackingScaling"

  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }
    target_value = 70.0  # Manter CPU média em 70%
  }
}
```

### Por que Security Group da EC2 não é criado pelo Terraform?

**Motivo:** Flexibilidade para reusar SGs existentes e evitar dependências circulares. O Terraform apenas **adiciona** a regra de ingress do ALB, permitindo que o SG seja gerenciado independentemente.

## 🚀 Próximos Passos

### Curto Prazo
- [ ] Adicionar HTTPS com ACM Certificate
- [ ] Configurar Route53 para DNS customizado (ex: `api.finance-tracker.com`)
- [ ] Implementar recuperação de senha do RDS via AWS SDK (Secrets Manager)
- [ ] Adicionar Auto Scaling Policies baseadas em CPU/memória

### Médio Prazo
- [ ] Configurar CloudWatch Dashboards personalizados
- [ ] Adicionar CloudWatch Alarms (CPU alta, Target Unhealthy, etc.)
- [ ] Implementar backup automatizado do RDS
- [ ] Adicionar WAF para proteção contra ataques

### Longo Prazo
- [ ] Migrar para ECS/Fargate (containerização)
- [ ] Adicionar ambientes de staging/dev com workspaces Terraform
- [ ] Implementar blue/green deployment
- [ ] Adicionar observabilidade com X-Ray ou Datadog

## 📖 Recursos Adicionais

- [AWS Auto Scaling Best Practices](https://docs.aws.amazon.com/autoscaling/ec2/userguide/as-scaling-best-practices.html)
- [Application Load Balancer Guide](https://docs.aws.amazon.com/elasticloadbalancing/latest/application/introduction.html)
- [Systems Manager Session Manager](https://docs.aws.amazon.com/systems-manager/latest/userguide/session-manager.html)
- [Terraform AWS Provider Docs](https://registry.terraform.io/providers/hashicorp/aws/latest/docs)

