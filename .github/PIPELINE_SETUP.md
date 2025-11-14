# 🚀 Pipeline CI/CD - Auto Scaling Group Deployment

## 📋 Visão Geral

Pipeline automatizado que faz deploy da aplicação Finance Tracker em um **Auto Scaling Group (ASG)** usando **OIDC** para autenticação na AWS, sem necessidade de credenciais estáticas.

### Arquitetura do Deploy

```
GitHub Actions → OIDC → AWS IAM Role → S3 + Launch Template + ASG + ALB
```

- **Autenticação**: OIDC (OpenID Connect) - Tokens temporários
- **Storage**: S3 para binários versionados
- **Compute**: Auto Scaling Group com Launch Template
- **Load Balancing**: Application Load Balancer com Target Group
- **Zero Downtime**: Rolling update com 50% de instâncias saudáveis

---

## 🔐 Pré-requisitos AWS

### 1. Criar OIDC Provider no IAM

```bash
aws iam create-open-id-connect-provider \
  --url https://token.actions.githubusercontent.com \
  --client-id-list sts.amazonaws.com \
  --thumbprint-list 6938fd4d98bab03faadb97b34396831e3780aea1
```

### 2. Criar IAM Role com Trust Policy

```bash
# Criar role usando o arquivo .github/role_iam/trust.json
aws iam create-role \
  --role-name GitHubActionsDeployRole \
  --assume-role-policy-document file://.github/role_iam/trust.json \
  --description "Role para GitHub Actions fazer deploy via OIDC"
```

### 3. Anexar Políticas à Role

```bash
# S3 Access
aws iam put-role-policy \
  --role-name GitHubActionsDeployRole \
  --policy-name S3AccessPolicy \
  --policy-document file://.github/role_iam/s3-access-policy.json

# EC2 Launch Template
aws iam put-role-policy \
  --role-name GitHubActionsDeployRole \
  --policy-name EC2LaunchTemplatePolicy \
  --policy-document file://.github/role_iam/ec2-launch-template-policy.json

# Auto Scaling
aws iam put-role-policy \
  --role-name GitHubActionsDeployRole \
  --policy-name AutoScalingPolicy \
  --policy-document file://.github/role_iam/ec2-auto-scaling-policy.json
```

### 4. Criar Bucket S3 para Binários

```bash
aws s3 mb s3://finance-tracker-releases --region us-east-1
```

### 5. Criar Infraestrutura AWS

**Você precisa ter previamente criado:**
- ✅ Launch Template (será atualizado pelo pipeline)
- ✅ Auto Scaling Group (será atualizado pelo pipeline)
- ✅ Application Load Balancer
- ✅ Target Group
- ✅ Security Groups
- ✅ IAM Instance Profile para as EC2

> **Nota**: A criação da infraestrutura pode ser feita via Terraform (veja documentação em `terraform/README.md`) ou manualmente via Console AWS.

---

## 🔑 Configurar GitHub Secrets

GitHub → Settings → Secrets and variables → Actions → New repository secret

### Secrets Necessários:

| Name | Value | Descrição |
|------|-------|-----------|
| **AWS_ROLE_ARN** | `arn:aws:iam::123456789012:role/GitHubActionsDeployRole` | ARN da IAM Role criada |
| **DATABASE_URL** | `postgres://user:pass@host:5432/db?sslmode=require` | String de conexão do RDS PostgreSQL |

**⚠️ Importante**: Faça URL encoding de caracteres especiais na senha do DATABASE_URL usando:

```python
import urllib.parse
senha = "MinhaSenh@#123"
print(urllib.parse.quote(senha))
# Resultado: MinhaSenh%40%23123
```

### Obter ARN da Role:

```bash
aws iam get-role \
  --role-name GitHubActionsDeployRole \
  --query 'Role.Arn' \
  --output text
```

---

## 🚀 Como Usar o Pipeline

### Deploy Automático (Push)

1. Faça commit na branch `main`:
```bash
git add .
git commit -m "feat: nova funcionalidade"
git push origin main
```

2. O pipeline executa automaticamente
3. Acompanhe em: **GitHub → Actions → Deploy to Auto Scaling Group**

### Deploy Manual (Workflow Dispatch)

1. Vá em: **GitHub → Actions → Deploy to Auto Scaling Group**
2. Clique em **"Run workflow"**
3. Selecione a branch → **"Run workflow"**

---

## 🔄 Fluxo do Pipeline

O pipeline automatiza o processo de deploy fazendo 3 ações principais:

### 1️⃣ **Build e Upload do Binário**
- Compila a aplicação Go para Linux AMD64
- Gera versão única baseada no hash do commit (7 caracteres)
- Envia o binário para S3: `s3://finance-tracker-releases/releases/{version}/finance-tracker`

### 2️⃣ **Atualização do Launch Template**
- Prepara script `user-data.sh` substituindo placeholders (versão, database URL)
- Codifica o script em base64
- Cria nova versão do Launch Template com o user-data atualizado
- Novas instâncias EC2 que subirem usarão este template para baixar o binário do S3

### 3️⃣ **Atualização do Auto Scaling Group**
- Associa a nova versão do Launch Template ao ASG
- Inicia Instance Refresh (rolling update)
- Substitui gradualmente as instâncias antigas pelas novas
- Monitora saúde das instâncias no Target Group
- Faz rollback automático em caso de falha

### 📊 Diagrama Simplificado

```
┌─────────────┐
│   GitHub    │
│   Actions   │
└──────┬──────┘
       │ 1. Build Go Binary
       │
       ▼
┌─────────────┐
│     S3      │ ← Armazena binário versionado
└─────────────┘
       │
       │ 2. Criar nova versão
       ▼
┌─────────────┐
│   Launch    │ ← User-data baixa binário do S3
│  Template   │
└──────┬──────┘
       │
       │ 3. Atualizar ASG
       ▼
┌─────────────┐
│    Auto     │ ← Rolling update das instâncias
│   Scaling   │
│    Group    │
└──────┬──────┘
       │
       ▼
┌─────────────┐
│     ALB     │ ← Distribui tráfego
│  (Healthy)  │
└─────────────┘
```

### Detalhamento dos Passos:

**Build & Test:**
1. Checkout do código
2. Autenticação AWS via OIDC (sem Access Keys)
3. Setup Go 1.25.3
4. Executa testes (`go test ./... -v`)
5. Compila binário para Linux AMD64

**Upload & Versionamento:**
6. Gera versão única (hash do commit)
7. Upload do binário para S3

**Deploy na Infraestrutura:**
8. Prepara user-data.sh com variáveis (versão, DATABASE_URL)
9. Cria nova versão do Launch Template
10. Atualiza Auto Scaling Group com nova versão
11. Inicia Instance Refresh (rolling update)
12. Aguarda conclusão do refresh
13. Verifica saúde das instâncias no Target Group
14. Exibe resumo do deploy
15. Rollback automático se falhar

---

## 🎯 Características do Deploy

### Zero Downtime (Sem Parar a Aplicação)

- **Rolling Update**: Substitui 50% das instâncias por vez
- **Health Checks**: ALB valida `/health` a cada 30s
- **MinHealthyPercentage: 50%**: Sempre mantém metade rodando
- **InstanceWarmup: 60s**: Aguarda 1 minuto antes de considerar healthy

### Versionamento

- **Versão**: Hash do commit SHA (primeiros 7 caracteres)
- **S3 Path**: `s3://finance-tracker-releases/releases/{version}/finance-tracker`
- **Launch Template**: Cada deploy cria nova versão (v1, v2, v3...)
- **Tags**: Instâncias recebem tags com versão, commit SHA, deployed by

### Rollback Automático

Se qualquer passo falhar:
1. Cancela Instance Refresh em andamento
2. Calcula versão anterior do Launch Template
3. Define versão anterior como default
4. Novas instâncias usarão versão antiga

---

## 📊 Monitoramento

### Ver Status do Deploy

```bash
# Status do Auto Scaling Group
aws autoscaling describe-auto-scaling-groups \
  --auto-scaling-group-names finance-tracker-asg

# Atividades do ASG (scale up/down, instance refresh)
aws autoscaling describe-scaling-activities \
  --auto-scaling-group-name finance-tracker-asg \
  --max-records 10

# Status do Instance Refresh
aws autoscaling describe-instance-refreshes \
  --auto-scaling-group-name finance-tracker-asg

# Saúde das instâncias no Target Group
aws elbv2 describe-target-health \
  --target-group-arn arn:aws:elasticloadbalancing:...
```

### CloudWatch Logs

```bash
# Logs das instâncias (se configurado CloudWatch Agent)
aws logs tail /aws/ec2/finance-tracker --follow
```

### Acessar Aplicação

```bash
# Obter DNS do Load Balancer
terraform output alb_dns_name

# Testar health check
curl http://finance-tracker-alb-123456.us-east-1.elb.amazonaws.com/health

# Response esperada:
{"status":"ok"}
```

---

## 🐛 Troubleshooting

### Pipeline falha na autenticação OIDC

**Erro**: `Not authorized to perform sts:AssumeRoleWithWebIdentity`

**Solução**:
1. Verifique se OIDC Provider foi criado
2. Confira se trust policy permite o repositório
3. Valide o ARN da role no secret `AWS_ROLE_ARN`

```bash
# Listar OIDC Providers
aws iam list-open-id-connect-providers

# Ver trust policy da role
aws iam get-role --role-name GitHubActionsDeployRole
```

### Instâncias não ficam healthy

**Causa**: Health check `/health` está falhando

**Debug**:
```bash
# SSH em uma instância (se tiver acesso)
ssh -i sua-chave.pem ec2-user@IP-INSTANCIA

# Ver logs do serviço
sudo journalctl -u finance-tracker -f

# Ver status
sudo systemctl status finance-tracker

# Testar health localmente
curl localhost:8080/health
```

**Soluções**:
- Verifique DATABASE_URL no secret
- Confirme que RDS permite conexões do Security Group do ASG
- Valide que user-data.sh está executando corretamente

### Instance Refresh fica travado

```bash
# Cancelar refresh manualmente
aws autoscaling cancel-instance-refresh \
  --auto-scaling-group-name finance-tracker-asg

# Ver motivo da falha
aws autoscaling describe-instance-refreshes \
  --auto-scaling-group-name finance-tracker-asg \
  --query 'InstanceRefreshes[0].[Status,StatusReason]'
```

### Rollback Manual

```bash
# Listar versões do Launch Template
aws ec2 describe-launch-template-versions \
  --launch-template-name finance-tracker-launch-template

# Voltar para versão específica (ex: v3)
aws ec2 modify-launch-template \
  --launch-template-name finance-tracker-launch-template \
  --default-version 3

# Atualizar ASG
aws autoscaling update-auto-scaling-group \
  --auto-scaling-group-name finance-tracker-asg \
  --launch-template "LaunchTemplateName=finance-tracker-launch-template,Version=3"

# Iniciar Instance Refresh manual
aws autoscaling start-instance-refresh \
  --auto-scaling-group-name finance-tracker-asg
```

---

## 📁 Estrutura de Arquivos do Pipeline

```
.github/
├── workflows/
│   └── deploy-asg.yml                    # Pipeline principal
├── role_iam/
│   ├── trust.json                        # Trust policy OIDC
│   ├── s3-access-policy.json            # Permissões S3
│   ├── ec2-launch-template-policy.json  # Permissões EC2
│   ├── ec2-auto-scaling-policy.json     # Permissões ASG
│   └── README.md                         # Documentação OIDC
└── PIPELINE_SETUP.md                     # Esta documentação

infra/
├── user-data.sh                          # Script de bootstrap EC2
├── docker-compose.yml                    # Compose para desenvolvimento
└── Dockerfile                            # Imagem Docker

terraform/
├── main.tf                               # Recursos AWS
├── variables.tf                          # Declaração de variáveis
├── outputs.tf                            # Outputs (DNS ALB, etc)
├── user-data.sh                          # User data template
├── README.md                             # Docs Terraform
└── prod/
    ├── terraform.tfvars                  # Valores produção
    └── backend.tfvars                    # Config S3 backend
```

---

## 🔒 Segurança

### Boas Práticas Implementadas

✅ **OIDC ao invés de Access Keys**: Tokens temporários que expiram  
✅ **Least Privilege**: IAM policies com permissões mínimas necessárias  
✅ **Secrets Encryption**: GitHub Secrets encriptados  
✅ **IMDSv2**: Metadata service v2 obrigatório nas instâncias  
✅ **Security Groups**: Tráfego restrito (ALB → EC2:8080)  
✅ **Database URL Sensitive**: Marcado como `sensitive` no Terraform  
✅ **SSL/TLS**: Conexão com RDS usando `sslmode=require`  

### Melhorias de Segurança Recomendadas

- [ ] Adicionar HTTPS no ALB com ACM Certificate
- [ ] Implementar WAF para proteção contra ataques
- [ ] Habilitar CloudTrail para auditoria
- [ ] Configurar GuardDuty para detecção de ameaças
- [ ] Adicionar Secrets Manager para DATABASE_URL
- [ ] Implementar VPC Flow Logs

---

## 💰 Estimativa de Custos (us-east-1)

Com configuração padrão (2 instâncias t3.micro):

| Recurso | Custo Mensal |
|---------|--------------|
| EC2 (2x t3.micro) | ~$15 |
| Application Load Balancer | ~$20 |
| S3 Storage | <$1 |
| Data Transfer | Variável |
| **Total** | **~$36/mês** |

---

## 🎯 Próximos Passos

### Melhorias no Pipeline

- [ ] Notificações no Slack/Discord em caso de falha
- [ ] Deploy com Blue-Green deployment
- [ ] Testes de integração automatizados
- [ ] Smoke tests após deploy
- [ ] Métricas customizadas no CloudWatch
- [ ] Dashboards de monitoramento
- [ ] Ambientes múltiplos (dev, staging, prod)

### Infraestrutura

- [ ] Configurar Route53 para DNS customizado
- [ ] Adicionar HTTPS com certificado ACM
- [ ] Implementar backup automatizado do RDS
- [ ] Configurar CloudWatch Dashboards
- [ ] Adicionar alertas SNS
- [ ] Implementar disaster recovery

---

## 📚 Documentação Relacionada

- [OIDC Configuration](.github/role_iam/README.md) - Explicação detalhada do OIDC
- [Terraform Documentation](terraform/README.md) - Guia de infraestrutura
- [Deploy ASG Guide](DEPLOY_ASG.md) - Setup manual do Auto Scaling Group
- [EC2 Configuration](configuracao_ec2.MD) - Configuração manual da EC2

---

## 🆘 Suporte

- **GitHub Issues**: Para bugs e feature requests
- **AWS Support**: Para problemas de infraestrutura
- **Documentação AWS**: https://docs.aws.amazon.com/autoscaling/
- **Documentação OIDC**: https://docs.github.com/en/actions/deployment/security-hardening-your-deployments/configuring-openid-connect-in-amazon-web-services

