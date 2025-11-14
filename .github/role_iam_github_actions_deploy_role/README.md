# IAM Role para GitHub Actions com OIDC

Esta pasta contém as políticas IAM necessárias para o GitHub Actions fazer deploy da aplicação usando **autenticação OIDC** (OpenID Connect) ao invés de credenciais estáticas (Access Keys).

## 📋 Índice

1. [O que é OpenID Connect (OIDC)?](#o-que-é-openid-connect-oidc)
2. [Por que usar OIDC ao invés de Access Keys?](#por-que-usar-oidc-ao-invés-de-access-keys)
3. [Como funciona o fluxo OIDC?](#como-funciona-o-fluxo-oidc)
4. [Arquivos de Políticas](#arquivos-de-políticas)
5. [Como Configurar](#como-configurar)

---

## 🔐 O que é OpenID Connect (OIDC)?

**OpenID Connect (OIDC)** é um protocolo de autenticação baseado em OAuth 2.0 que permite que sistemas externos (como GitHub Actions) se autentiquem em serviços cloud (como AWS) **sem precisar armazenar credenciais de longo prazo**.

### Conceitos Principais:

- **Identity Provider (IdP)**: Quem emite a identidade → GitHub
- **Service Provider (SP)**: Quem consome/valida a identidade → AWS
- **JWT Token**: Token temporário assinado digitalmente com informações do contexto
- **Trust Relationship**: Configuração que define quem pode assumir a role

### Como funciona (simplificado):

```
┌──────────────┐                    ┌──────────────┐                    ┌──────────────┐
│  GitHub      │                    │   GitHub     │                    │     AWS      │
│  Actions     │                    │   (OIDC)     │                    │     IAM      │
│  Workflow    │                    │   Provider   │                    │              │
└──────┬───────┘                    └──────┬───────┘                    └──────┬───────┘
       │                                   │                                   │
       │ 1. Solicita token OIDC            │                                   │
       ├──────────────────────────────────>│                                   │
       │                                   │                                   │
       │ 2. Retorna JWT Token              │                                   │
       │    (assinado digitalmente)        │                                   │
       │<──────────────────────────────────┤                                   │
       │                                   │                                   │
       │ 3. AssumeRoleWithWebIdentity      │                                   │
       │    (envia JWT Token)              │                                   │
       ├───────────────────────────────────────────────────────────────────────>│
       │                                   │                                   │
       │                                   │ 4. Valida token com GitHub        │
       │                                   │<──────────────────────────────────┤
       │                                   │                                   │
       │                                   │ 5. Token válido ✓                 │
       │                                   ├──────────────────────────────────>│
       │                                   │                                   │
       │ 6. Retorna credenciais temporárias (15min - 1h)                      │
       │<───────────────────────────────────────────────────────────────────────┤
       │                                   │                                   │
       │ 7. Usa credenciais para fazer deploy                                 │
       ├───────────────────────────────────────────────────────────────────────>│
       │                                   │                                   │
```

---

## 🎯 Por que usar OIDC ao invés de Access Keys?

### ❌ Problemas com Access Keys Estáticas:

1. **Credenciais de Longo Prazo**: Não expiram automaticamente
2. **Risco de Vazamento**: Podem ser expostas em logs, commits, etc.
3. **Rotação Manual**: Precisa atualizar manualmente nos secrets
4. **Sem Auditoria Granular**: Difícil rastrear qual workflow usou
5. **Violação de Princípio de Mínimo Privilégio**: Mesma key para tudo

### ✅ Vantagens do OIDC:

1. **Credenciais Temporárias**: Token expira em minutos/horas
2. **Sem Secrets Armazenados**: GitHub gera token on-demand
3. **Rotação Automática**: Novo token a cada execução
4. **Auditoria Detalhada**: Sabe exatamente qual repo/branch/commit
5. **Granularidade**: Pode limitar por repo, branch, ambiente
6. **Menos Superfície de Ataque**: Nada para vazar nos secrets

---

## 🔄 Como funciona o fluxo OIDC?

### Passo a Passo Detalhado:

#### 1. **GitHub Actions Solicita Token**
```yaml
permissions:
  id-token: write   # Necessário para solicitar token OIDC
  contents: read
```

O workflow precisa dessa permissão para pedir um token JWT ao GitHub.

#### 2. **GitHub Gera JWT Token**

O token contém informações (claims) sobre o contexto:

```json
{
  "iss": "https://token.actions.githubusercontent.com",
  "aud": "sts.amazonaws.com",
  "sub": "repo:danielgundim/finance-tracker:ref:refs/heads/main",
  "repository": "danielgundim/finance-tracker",
  "ref": "refs/heads/main",
  "sha": "abc123...",
  "workflow": "Deploy to Auto Scaling Group",
  "actor": "danielgundim",
  "exp": 1699999999  // Expira em X minutos
}
```

**Claims importantes:**
- `iss` (issuer): Quem emitiu → GitHub
- `aud` (audience): Para quem é → AWS STS
- `sub` (subject): Identifica repo:branch → `repo:danielgundim/finance-tracker:ref:refs/heads/main`
- `exp` (expiration): Quando expira

#### 3. **GitHub Actions Assume Role na AWS**

```yaml
- name: Configure AWS credentials
  uses: aws-actions/configure-aws-credentials@v4
  with:
    role-to-assume: ${{ secrets.AWS_ROLE_ARN }}
    aws-region: us-east-1
```

Internamente, faz:
```bash
aws sts assume-role-with-web-identity \
  --role-arn arn:aws:iam::123456789012:role/GitHubActionsRole \
  --role-session-name GitHubActions-deploy \
  --web-identity-token <JWT_TOKEN_DO_GITHUB>
```

#### 4. **AWS Valida o Token**

1. **Verifica assinatura**: Token foi realmente assinado pelo GitHub?
2. **Valida audiência**: `aud` é `sts.amazonaws.com`?
3. **Checa expiração**: Token ainda está válido?
4. **Valida Trust Policy**: O `sub` bate com o permitido na trust policy?

#### 5. **AWS Retorna Credenciais Temporárias**

```json
{
  "Credentials": {
    "AccessKeyId": "ASIA...",
    "SecretAccessKey": "...",
    "SessionToken": "...",
    "Expiration": "2025-11-13T15:30:00Z"
  }
}
```

Essas credenciais são válidas por **1 hora** (padrão) e dão acesso apenas às permissões da role.

---

## 📄 Arquivos de Políticas

### 1. `trust.json` - Trust Policy (Quem pode assumir a role)

**Objetivo**: Define **QUEM** pode assumir esta IAM Role.

```json
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Effect": "Allow",
            "Principal": {
                "Federated": "arn:aws:iam::031400835226:oidc-provider/token.actions.githubusercontent.com"
            },
            "Action": "sts:AssumeRoleWithWebIdentity",
            "Condition": {
                "StringEquals": {
                    "token.actions.githubusercontent.com:aud": "sts.amazonaws.com"
                },
                "StringLike": {
                    "token.actions.githubusercontent.com:sub": [
                        "repo:danielgundim/finance-tracker:*"
                    ]
                }
            }
        }
    ]
}
```

#### 🔍 Explicação Detalhada:

**`Principal.Federated`**
- Especifica o **OIDC Provider** confiável
- `arn:aws:iam::031400835226:oidc-provider/token.actions.githubusercontent.com`
- Significa: "Confio em tokens vindos do GitHub"

**`Action`**
- `sts:AssumeRoleWithWebIdentity`: Permite assumir role usando token OIDC
- Diferente de `sts:AssumeRole` que usa Access Keys

**`Condition.StringEquals`**
- `token.actions.githubusercontent.com:aud`: Valida a audiência do token
- Deve ser exatamente `sts.amazonaws.com`
- Garante que o token foi criado para AWS

**`Condition.StringLike`**
- `token.actions.githubusercontent.com:sub`: Valida o subject (quem está executando)
- `repo:danielgundim/finance-tracker:*`: Qualquer branch/tag deste repositório
- Pode ser mais restritivo:
  - `repo:danielgundim/finance-tracker:ref:refs/heads/main` → Só branch main
  - `repo:danielgundim/finance-tracker:environment:production` → Só ambiente prod

**⚠️ Nota**: Há uma duplicação no array `sub` (mesmo repo 2x), pode remover uma linha.

---

### 2. `s3-access-policy.json` - Acesso ao S3

**Objetivo**: Permite **upload e download** de binários no bucket S3.

```json
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Effect": "Allow",
            "Action": [
                "s3:PutObject",      // Upload de arquivos
                "s3:GetObject",      // Download de arquivos
                "s3:ListBucket",     // Listar objetos no bucket
                "s3:DeleteObject"    // Deletar objetos (opcional)
            ],
            "Resource": [
                "arn:aws:s3:::finance-tracker-releases",      // Bucket
                "arn:aws:s3:::finance-tracker-releases/*"     // Objetos dentro
            ]
        }
    ]
}
```

#### 🔍 Explicação Detalhada:

**Ações Permitidas:**

1. **`s3:PutObject`**
   - Fazer upload de arquivos
   - Usado no passo: `aws s3 cp finance-tracker s3://bucket/releases/...`

2. **`s3:GetObject`**
   - Baixar arquivos do S3
   - Útil para rollback ou verificações

3. **`s3:ListBucket`**
   - Listar objetos dentro do bucket
   - Exemplo: `aws s3 ls s3://bucket/releases/`

4. **`s3:DeleteObject`**
   - Deletar versões antigas
   - Opcional, pode remover se não precisar

**Recursos (Resource):**

- `arn:aws:s3:::finance-tracker-releases`: Permissão no bucket (necessário para ListBucket)
- `arn:aws:s3:::finance-tracker-releases/*`: Permissão nos objetos dentro do bucket

**Uso no Pipeline:**
```bash
# Upload do binário (usa s3:PutObject)
aws s3 cp finance-tracker s3://finance-tracker-releases/releases/abc1234/finance-tracker
```

---

### 3. `ec2-launch-template-policy.json` - Gerenciamento de Launch Templates

**Objetivo**: Permite **criar e modificar** versões do Launch Template.

```json
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Effect": "Allow",
            "Action": [
                "ec2:CreateLaunchTemplateVersion",      // Criar nova versão
                "ec2:ModifyLaunchTemplate",             // Modificar template
                "ec2:DescribeLaunchTemplates",          // Listar templates
                "ec2:DescribeLaunchTemplateVersions"    // Listar versões
            ],
            "Resource": "*"
        }
    ]
}
```

#### 🔍 Explicação Detalhada:

**Ações Permitidas:**

1. **`ec2:CreateLaunchTemplateVersion`**
   - Cria nova versão do Launch Template com user-data atualizado
   - Cada deploy gera uma nova versão (v1, v2, v3...)

2. **`ec2:ModifyLaunchTemplate`**
   - Modifica configurações do template (ex: definir versão padrão)
   - Usado para atualizar qual versão é a "default"

3. **`ec2:DescribeLaunchTemplates`**
   - Lista Launch Templates existentes
   - Necessário para validar que o template existe

4. **`ec2:DescribeLaunchTemplateVersions`**
   - Lista versões de um template específico
   - Útil para rollback (voltar para versão anterior)

**⚠️ Resource "*"**: 
- Permite operação em qualquer Launch Template
- Mais seguro seria especificar o ARN do template:
  ```json
  "Resource": "arn:aws:ec2:us-east-1:031400835226:launch-template/lt-xxxxx"
  ```

**Uso no Pipeline:**
```bash
# Criar nova versão
aws ec2 create-launch-template-version \
  --launch-template-name finance-tracker-lt \
  --source-version '$Latest' \
  --launch-template-data '{"UserData": "..."}'
```

---

### 4. `ec2-auto-scaling-policy.json` - Gerenciamento de Auto Scaling

**Objetivo**: Permite **atualizar e monitorar** o Auto Scaling Group e Load Balancer.

```json
{
    "Version": "2012-10-17",
    "Statement": [
        {
            "Effect": "Allow",
            "Action": [
                "autoscaling:UpdateAutoScalingGroup",       // Atualizar ASG
                "autoscaling:DescribeAutoScalingGroups",    // Listar ASGs
                "autoscaling:StartInstanceRefresh",         // Iniciar rolling update
                "autoscaling:DescribeInstanceRefreshes",    // Status do refresh
                "autoscaling:CancelInstanceRefresh",        // Cancelar refresh
                "elasticloadbalancing:DescribeTargetHealth",  // Saúde das instâncias
                "elasticloadbalancing:DescribeTargetGroups"   // Info do Target Group
            ],
            "Resource": "*"
        }
    ]
}
```

#### 🔍 Explicação Detalhada:

**Ações de Auto Scaling:**

1. **`autoscaling:UpdateAutoScalingGroup`**
   - Atualiza configuração do ASG (ex: nova versão do Launch Template)
   - Usado para associar nova versão ao ASG

2. **`autoscaling:DescribeAutoScalingGroups`**
   - Lista e obtém informações dos ASGs
   - Necessário para validar estado antes de atualizar

3. **`autoscaling:StartInstanceRefresh`**
   - Inicia processo de **rolling update**
   - Substitui instâncias gradualmente (50% por vez no nosso caso)

4. **`autoscaling:DescribeInstanceRefreshes`**
   - Monitora status do Instance Refresh
   - Retorna: `Pending`, `InProgress`, `Successful`, `Failed`, `Cancelled`

5. **`autoscaling:CancelInstanceRefresh`**
   - Cancela um Instance Refresh em andamento
   - Usado no rollback se deploy falhar

**Ações de Elastic Load Balancing:**

6. **`elasticloadbalancing:DescribeTargetHealth`**
   - Verifica saúde das instâncias no Target Group
   - Garante que pelo menos 1 instância está `healthy` antes de concluir

7. **`elasticloadbalancing:DescribeTargetGroups`**
   - Obtém informações do Target Group
   - Necessário para pegar o ARN do TG associado ao ASG

**Uso no Pipeline:**
```bash
# Atualizar ASG
aws autoscaling update-auto-scaling-group \
  --auto-scaling-group-name finance-tracker-asg \
  --launch-template "LaunchTemplateName=finance-tracker-lt,Version=5"

# Iniciar rolling update
aws autoscaling start-instance-refresh \
  --auto-scaling-group-name finance-tracker-asg \
  --preferences '{"MinHealthyPercentage": 50}'

# Verificar saúde
aws elbv2 describe-target-health --target-group-arn arn:aws:...
```

---

## 🛠️ Como Configurar

### Passo 1: Criar OIDC Provider na AWS

```bash
aws iam create-open-id-connect-provider \
  --url https://token.actions.githubusercontent.com \
  --client-id-list sts.amazonaws.com \
  --thumbprint-list 6938fd4d98bab03faadb97b34396831e3780aea1
```

**Explicação:**
- `--url`: Endpoint do GitHub OIDC
- `--client-id-list`: Audiência esperada (AWS STS)
- `--thumbprint-list`: Impressão digital do certificado SSL do GitHub

### Passo 2: Criar IAM Role

```bash
aws iam create-role \
  --role-name GitHubActionsDeployRole \
  --assume-role-policy-document file://trust.json \
  --description "Role para GitHub Actions fazer deploy via OIDC"
```

### Passo 3: Anexar Políticas à Role

```bash
# S3 Access
aws iam put-role-policy \
  --role-name GitHubActionsDeployRole \
  --policy-name S3AccessPolicy \
  --policy-document file://s3-access-policy.json

# EC2 Launch Template
aws iam put-role-policy \
  --role-name GitHubActionsDeployRole \
  --policy-name EC2LaunchTemplatePolicy \
  --policy-document file://ec2-launch-template-policy.json

# Auto Scaling
aws iam put-role-policy \
  --role-name GitHubActionsDeployRole \
  --policy-name AutoScalingPolicy \
  --policy-document file://ec2-auto-scaling-policy.json
```

### Passo 4: Obter ARN da Role

```bash
aws iam get-role --role-name GitHubActionsDeployRole --query 'Role.Arn' --output text
```

Resultado:
```
arn:aws:iam::031400835226:role/GitHubActionsDeployRole
```

### Passo 5: Adicionar Secret no GitHub

1. Vá em: **Settings** → **Secrets and variables** → **Actions**
2. Clique em **New repository secret**
3. Nome: `AWS_ROLE_ARN`
4. Valor: `arn:aws:iam::031400835226:role/GitHubActionsDeployRole`

### Passo 6: Usar no Workflow

```yaml
permissions:
  id-token: write   # OBRIGATÓRIO para OIDC
  contents: read

- name: Configure AWS credentials
  uses: aws-actions/configure-aws-credentials@v4
  with:
    role-to-assume: ${{ secrets.AWS_ROLE_ARN }}
    aws-region: us-east-1
```

---

## 🔒 Boas Práticas de Segurança

### 1. **Restringir por Branch**

Ao invés de:
```json
"token.actions.githubusercontent.com:sub": "repo:danielgundim/finance-tracker:*"
```

Use:
```json
"token.actions.githubusercontent.com:sub": "repo:danielgundim/finance-tracker:ref:refs/heads/main"
```

### 2. **Restringir por Ambiente**

Para workflows com `environment`:
```json
"token.actions.githubusercontent.com:sub": "repo:danielgundim/finance-tracker:environment:production"
```

### 3. **Usar Resource ARNs Específicos**

Ao invés de `"Resource": "*"`, use ARNs específicos:
```json
"Resource": [
  "arn:aws:ec2:us-east-1:031400835226:launch-template/lt-xxxxx",
  "arn:aws:autoscaling:us-east-1:031400835226:autoScalingGroup:*:autoScalingGroupName/finance-tracker-asg"
]
```

### 4. **Tempo de Expiração Curto**

Configure `max-session-duration` na role:
```bash
aws iam update-role \
  --role-name GitHubActionsDeployRole \
  --max-session-duration 3600  # 1 hora (mínimo)
```

### 5. **Monitoramento com CloudTrail**

Habilite CloudTrail para auditar todas as ações:
```bash
aws cloudtrail lookup-events \
  --lookup-attributes AttributeKey=Username,AttributeValue=GitHubActionsDeployRole
```

---

## 🧪 Testar OIDC Localmente

Você pode testar se o OIDC está funcionando:

```bash
# Simular assumeRoleWithWebIdentity (não funciona localmente, apenas no GitHub Actions)
# Mas você pode validar a trust policy:

aws iam get-role --role-name GitHubActionsDeployRole --query 'Role.AssumeRolePolicyDocument'
```

---

## 📊 Comparação: OIDC vs Access Keys

| Aspecto | Access Keys | OIDC |
|---------|-------------|------|
| **Duração** | Permanente (até revogar) | Temporária (1h) |
| **Armazenamento** | GitHub Secrets | Nenhum |
| **Rotação** | Manual | Automática |
| **Auditoria** | Difícil rastrear contexto | Contexto completo (repo/branch/commit) |
| **Superfície de Ataque** | Alta (se vazar, vale forever) | Baixa (expira rápido) |
| **Complexidade** | Simples | Média |
| **Recomendação AWS** | ❌ Evitar | ✅ Preferir |

---

## 🐛 Troubleshooting

### Erro: "Not authorized to perform sts:AssumeRoleWithWebIdentity"

**Causa**: Trust policy não permite o repositório ou branch.

**Solução**: Verifique se o `sub` no trust.json inclui seu repo:
```json
"token.actions.githubusercontent.com:sub": "repo:danielgundim/finance-tracker:*"
```

### Erro: "No OpenIDConnect provider found"

**Causa**: OIDC Provider não foi criado na AWS.

**Solução**: Execute:
```bash
aws iam create-open-id-connect-provider \
  --url https://token.actions.githubusercontent.com \
  --client-id-list sts.amazonaws.com \
  --thumbprint-list 6938fd4d98bab03faadb97b34396831e3780aea1
```

### Erro: "User is not authorized to perform: ec2:CreateLaunchTemplateVersion"

**Causa**: Política não está anexada à role.

**Solução**: Anexe as políticas usando `aws iam put-role-policy`.

---

## 📚 Referências

- [GitHub Actions - Configuring OpenID Connect in AWS](https://docs.github.com/en/actions/deployment/security-hardening-your-deployments/configuring-openid-connect-in-amazon-web-services)
- [AWS - Creating OpenID Connect (OIDC) identity providers](https://docs.aws.amazon.com/IAM/latest/UserGuide/id_roles_providers_create_oidc.html)
- [AWS - AssumeRoleWithWebIdentity API](https://docs.aws.amazon.com/STS/latest/APIReference/API_AssumeRoleWithWebIdentity.html)

---

## ✅ Resumo

- ✅ **OIDC elimina necessidade de Access Keys estáticas**
- ✅ **trust.json**: Define quem pode assumir a role (GitHub do repo específico)
- ✅ **s3-access-policy.json**: Permite upload/download de binários no S3
- ✅ **ec2-launch-template-policy.json**: Permite criar versões do Launch Template
- ✅ **ec2-auto-scaling-policy.json**: Permite gerenciar ASG e verificar saúde do ALB
- ✅ **Tokens são temporários e expiram automaticamente**
- ✅ **Auditoria completa através de CloudTrail**
