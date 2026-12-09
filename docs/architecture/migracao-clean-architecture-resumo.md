# Migração para Clean Architecture: resumo

Este documento explica o que mudou na migração de MVC para Clean Architecture, quais pacotes foram criados e por que existe o `ArquiteturaTest` (ArchUnit).

## 1. O que foi feito

### Antes (MVC)
```text
controller/   service/   repository/   dto/   domain/   mapper/   security/   config/
```
Tudo conhecia tudo. O `service` recebia DTOs e entities JPA, usava `@Transactional` e anotações do Spring. A regra de negócio estava misturada com detalhes de framework e de banco.

### Depois (Clean Architecture)
Separamos o código em três blocos. A regra principal é que **as dependências apontam para dentro**: `adapter` e `infra` conhecem o `core`, e o `core` não conhece ninguém.

```text
        ┌───────────────────────────────┐
        │ infra  (monta tudo)           │
        │  ┌─────────────────────────┐  │
        │  │ adapter (web/persistence)│ │
        │  │  ┌───────────────────┐  │  │
        │  │  │ core (negócio)    │  │  │
        │  │  └───────────────────┘  │  │
        │  └─────────────────────────┘  │
        └───────────────────────────────┘
        setas de dependência: de fora para dentro
```

Todos os contextos foram migrados: **Cliente, Veículo, Serviço, ItemEstoque, MovimentacaoEstoque, Orçamento, OrdemServiço e Usuário/Auth**.

### Mudanças de comportamento e correções no caminho
- Orçamento é dono das suas linhas (`ItemOrcamento`) e dos serviços orçados. A OrdemServiço é dona do histórico de status e dos itens. Entre contextos, a referência é só por **id**.
- Regras de transição de status da OS ficam no enum `StatusOrdemServico` (core), não mais no service.
- Controllers carregam o `@Transactional`; os casos de uso são classes Java puras.
- Corrigido bug antigo: `GET /api/ordem-servico?clienteId=` retornava 500 por causa de um nome de campo errado em `OrcamentoJpaEntity` (`clienteJpaEntity` → `cliente`).
- Removido código morto (`OrcamentoService.responder` e a exceção associada, que não tinham endpoint).
- O login, antes `AuthService`, virou o caso de uso `AutenticarUsuarioUseCase`.

## 2. Pacotes criados

Base: `src/main/java/com/kap/mechanics_api`

### `core/<contexto>/`: o negócio
Existe um conjunto de pacotes por contexto (`cliente`, `veiculo`, `servico`, `itemestoque`, `movimentacaoestoque`, `orcamento`, `ordemservico`, `usuario`).

| Pacote | O que tem | Por quê |
|---|---|---|
| `domain` | Entidades e regras do negócio (`Cliente`, `Orcamento`, `StatusOrdemServico`...) | Objetos Java puros, sem JPA nem Spring. É o que o sistema *é*. |
| `gateway` | **Interfaces** (portas) do que o core precisa do mundo externo (`ClienteGateway`, `UsuarioGateway`...) | O core diz *o que* precisa ("salvar um cliente"), sem saber *como* (JPA, Mongo, API). |
| `usecase` | Casos de uso (`CadastrarClienteUseCase`...) e exceções de negócio | Cada ação do sistema é uma classe. Orquestra o domínio usando as portas. |

### `adapter/`: tradução entre o mundo externo e o core
| Pacote | O que tem | Por quê |
|---|---|---|
| `adapter/web` | Controllers REST, `*WebMapper`, `NenhumCampoInformadoException` | Converte HTTP/JSON em chamadas de caso de uso. |
| `adapter/web/dto/<contexto>` | DTOs de entrada e saída | O contrato da API fica separado do domínio, então mudar o JSON não mexe no negócio. |
| `adapter/web/doc` | Interfaces `*ControllerDoc` com as anotações do OpenAPI | Tira o ruído do Swagger dos controllers. |
| `adapter/persistence` | `*JpaGateway` (implementam as portas do core) e `*JpaMapper` | É aqui que a porta `ClienteGateway` vira JPA de verdade. |
| `adapter/persistence/entity` | Entities JPA (`*JpaEntity`) | Modelo de banco separado do modelo de domínio. |
| `adapter/persistence/repository` | Repositories do Spring Data | Detalhe de persistência, usado só pelos gateways. |
| `adapter/security` | `CriptografiaSenhaAdapter` | Implementa a porta de criptografia de senha. |

### `infra/`: a "cola"
| Item | Por quê |
|---|---|
| `*UseCaseConfig` (um por contexto) | Os casos de uso são POJOs sem `@Service`. Estas classes `@Configuration` criam os beans e injetam os gateways. |
| `infra/security` (`SecurityConfig`, `JwtService`, `CustomUserDetailsService`, `SpringSecurityAutenticacaoGateway`) | Spring Security e JWT são detalhes de framework. |
| `GlobalExceptionHandler`, `OpenApiConfig`, `ClockConfig` | Configuração transversal da aplicação. |

### Pacotes que deixaram de existir
`controller`, `service`, `repository`, `dto`, `documentation`, `domain`, `mapper`, `exception`, `config`, `security`.

## 3. Por que o ArchUnit (`ArquiteturaTest`)

### O problema que ele resolve
Clean Architecture é uma **convenção**. Nada no Java impede um `import` errado. Basta alguém, por pressa, usar uma `ClienteJpaEntity` dentro de um caso de uso, ou injetar um `Repository` num controller. O código compila, os testes passam, e a arquitetura vai erodindo sem ninguém perceber. Isso aconteceu de verdade neste projeto: erros de core importando tipos de adapter/DTO apareceram mais de uma vez durante a migração, e o merge com a branch do colega reintroduziu imports de pacotes antigos.

O ArchUnit é um teste automatizado que **lê o bytecode e falha o build se uma regra de dependência for quebrada**. Ele funciona como um "guarda" que não depende de lembrar da regra em code review.

### Regras atuais (`src/test/java/.../ArquiteturaTest.java`)

| Regra | O que impede | Por quê |
|---|---|---|
| `coreNaoDependeDeFrameworks` | `core` importar Spring, jakarta, Hibernate ou MapStruct | O core precisa ser testável sem subir framework e sobreviver à troca de tecnologia. |
| `coreNaoDependeDasCamadasExternas` | `core` importar `adapter`, `infra` ou pacotes legados | É a **Regra de Dependência**: o centro não conhece a borda. |
| `webNaoDependeDaPersistencia` | controller usar entity/repository/Spring Data | Evita pular o caso de uso e falar direto com o banco. |
| `persistenciaNaoDependeDaWeb` | gateway JPA usar DTO ou Spring Web | O banco não deve conhecer o formato da API. |
| `adaptersNaoDependemDeInfra` | `adapter` importar `infra` | `infra` monta tudo e depende dos adapters, não o contrário. Evita dependência circular. |
| `semPacotesLegados` | recriar `controller`, `service`, `dto`, etc. | Garante que o MVC antigo não volte, por exemplo num merge. |

### Um exemplo real
Ao migrar o login, movi o `AuthService` para `infra/security`. Tudo compilou e os testes passaram. A regra `adaptersNaoDependemDeInfra` falhou porque o `AuthController` (adapter) dependia dele. O problema era real, e a solução foi criar o caso de uso `AutenticarUsuarioUseCase` com uma porta, em vez de um controller falando com uma classe de infraestrutura.

### Como usar no dia a dia
- Roda junto com os demais testes (`sh ./mvnw -o test`).
- Se falhar, a mensagem lista cada classe e linha que violou a regra. Em geral a correção é criar ou usar uma porta (`gateway`) em vez de importar a classe de fora.
- Para uma regra nova, basta adicionar um `@ArchTest static final ArchRule` no mesmo arquivo.

## 4. Como ler o fluxo de uma requisição

```text
POST /api/cliente
  → adapter/web/ClienteController          (recebe o DTO, chama o caso de uso)
  → core/cliente/usecase/CadastrarCliente  (aplica a regra de negócio)
  → core/cliente/gateway/ClienteGateway    (interface)
  → adapter/persistence/ClienteJpaGateway  (implementação com JPA)
  → adapter/persistence/repository         (Spring Data → banco)
```
A resposta volta pelo mesmo caminho, e cada mapper converte entre DTO, domínio e entity.

## 5. Referências
- Decisão formal: `docs/architecture/adr-0001-clean-architecture.md`
- Estudo e roteiro da migração: `docs/architecture/clean-architecture-estudo.md`
- Primeiro contexto migrado, passo a passo: `docs/architecture/migracao-cliente-resumo.md`
