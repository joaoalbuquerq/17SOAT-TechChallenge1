# Clean Architecture: guia de estudo e migração do KAP Mechanics API

> Material de estudo para migrar o projeto de MVC em camadas para Clean Architecture.
> Os exemplos usam as classes reais do projeto (principalmente o fluxo de **Cliente** e o de **Ordem de Serviço**).

---

## Sumário

1. [Onde o projeto está hoje](#1-onde-o-projeto-está-hoje)
2. [A ideia central: a Regra de Dependência](#2-a-ideia-central-a-regra-de-dependência)
3. [Os componentes da Clean Architecture](#3-os-componentes-da-clean-architecture)
4. [Por que o controller "vira outra coisa"](#4-por-que-o-controller-vira-outra-coisa)
5. [Por que tirar o JPA das entidades](#5-por-que-tirar-o-jpa-das-entidades)
6. [Antes e depois: o fluxo de Cadastrar Cliente](#6-antes-e-depois-o-fluxo-de-cadastrar-clienteJpaEntity)
7. [Estrutura de pacotes alvo](#7-estrutura-de-pacotes-alvo)
8. [Como pensar ao migrar cada funcionalidade](#8-como-pensar-ao-migrar-cada-funcionalidade)
9. [Roteiro de migração do projeto](#9-roteiro-de-migração-do-projeto)
10. [Pontos de atenção](#10-pontos-de-atenção)
11. [Glossário rápido](#11-glossário-rápido)

---

## 1. Onde o projeto está hoje

O projeto está organizado em **camadas técnicas** (MVC com services):

```
com.kap.mechanics_api
├── controller/      @RestController
├── service/         regras de negócio + orquestração + conversão de DTO
├── repository/      Spring Data JPA
├── domain/          entidades @Entity (JPA)
├── dto/             records de request/response HTTP
├── mapper/          MapStruct (entidade ↔ DTO)
├── exception/       exceções de negócio
├── enums/
├── config/ security/ infra/ documentation/
```

Esses são os problemas que a migração resolve:

| Problema | Onde aparece |
|---|---|
| O domínio é só dados: entidades JPA com getters/setters e nenhuma regra | `domain/Cliente.java`, `domain/OrdemServico.java` |
| A regra de negócio fica no service. A máquina de estados da OS está num `switch` de um `@Component` | `service/TransicaoStatusOrdemServico.java` (`transicoesValidas`) |
| Validação de CPF/CNPJ **duplicada** em dois services | `ClienteService.buscarPorDocumento` e `OrdemServicoService.obterIdCliente` |
| Data de criação definida em **dois lugares** | `Cliente.prePersist()` (`@PrePersist`) e `ClienteService.salvar` |
| O service recebe e devolve DTOs HTTP | `ClienteService.salvar(CriacaoClienteRequestDTO)`, `OrdemServicoService.listarPorCliente` |
| Services chamam outros services diretamente (OS → Estoque → Itens) | `TransicaoStatusOrdemServico` |
| Remendo de injeção | `if (ordemServicoItemService != null)` em `TransicaoStatusOrdemServico` |
| `LocalDateTime.now()` espalhado, o que dificulta os testes | vários services |
| O status da OS é uma **linha de tabela** buscada por nome, em vez de um conceito do domínio | `StatusOrdemServico` + `statusRepository.findByNome(...)` |

**Ponto positivo:** já existem testes de controller, de service e de integração por feature. Eles são a rede de segurança da migração, porque se o contrato HTTP não mudar, esses testes precisam continuar passando.

---

## 2. A ideia central: a Regra de Dependência

A Clean Architecture se resume a **uma regra**:

> **O código de dentro não conhece o código de fora.**
> Os `import`s só apontam para dentro.

```
┌──────────────────────────────────────────────────────────┐
│ Frameworks & Drivers     Spring MVC, JPA, Postgres, JWT  │
│  ┌────────────────────────────────────────────────────┐  │
│  │ Interface Adapters   Controller, Presenter, Gateway│  │
│  │  ┌──────────────────────────────────────────────┐  │  │
│  │  │ Use Cases     CadastrarCliente, Transicionar…│  │  │
│  │  │  ┌────────────────────────────────────────┐  │  │  │
│  │  │  │ Entities   Cliente, CpfCnpj, OrdemServ.│  │  │  │
│  │  │  └────────────────────────────────────────┘  │  │  │
│  │  └──────────────────────────────────────────────┘  │  │
│  └────────────────────────────────────────────────────┘  │
└──────────────────────────────────────────────────────────┘
              dependências (imports) →  sempre para DENTRO
```

### A pergunta que decide onde uma classe fica

> **"Se eu trocar o Spring, o Postgres ou o REST por outra coisa, esta classe precisa mudar?"**

| Resposta | Camada | Exemplo |
|---|---|---|
| Não muda nunca, é regra da oficina | **Entity** | "Uma OS não pode ir de RECEBIDA para ENTREGUE" |
| Só muda quando o **processo** do negócio muda | **Use Case** | "Ao iniciar a execução, copiar os itens do orçamento e baixar o estoque" |
| Muda quando o **formato** de entrada ou saída muda (JSON, SQL) | **Interface Adapter** | Converter `CriacaoClienteRequestDTO` para os dados do use case |
| É a ferramenta em si | **Framework & Driver** | Spring Data, Hibernate, Spring Security |

---

## 3. Os componentes da Clean Architecture

| Camada | Componente | O que faz | Onde está hoje no projeto |
|---|---|---|---|
| Entities | **Entidade** | Objeto com identidade e regras que valem sempre | `domain/` (mas com JPA e sem regras) |
| Entities | **Value Object** | Valor sem identidade que se autovalida (`CpfCnpj`, `Placa`, `Dinheiro`) | Não existe (hoje são `String` e `BigDecimal` soltos) |
| Use Cases | **Caso de uso** | O passo a passo de **uma** ação do usuário. Orquestra entidades e gateways | Cada **método** de `service/` |
| Use Cases | **Interface do Gateway** | Contrato do tipo "preciso salvar/buscar X", **declarado pelo core** | Não existe (o service usa `JpaRepository` direto) |
| Interface Adapters | **Controller** | Converte a entrada externa em entrada do use case e o chama | `controller/` (mas o service recebe o DTO HTTP) |
| Interface Adapters | **Presenter** | Converte a saída do use case no formato de resposta | Mappers `entityToDto`, chamados **dentro do service** |
| Interface Adapters | **Implementação do Gateway** | Implementa o contrato usando JPA ou outra tecnologia | Não existe |
| Frameworks & Drivers | Spring Data, JPA, Web, Security, Flyway | Ferramentas | `repository/`, `config/`, `security/` |

### O problema atual numa única função

O `ClienteService.salvar` faz o papel das **quatro camadas** ao mesmo tempo:

```java
public CriacaoClienteResponseDTO salvar(CriacaoClienteRequestDTO clienteDTO) {  // formato HTTP entra e sai  → Adapter
    Cliente clienteJpaEntity = clienteMapper.dtoToEntity(clienteDTO);                    // tradução                 → Adapter
    clienteJpaEntity.setDataCriacao(LocalDateTime.now());                               // regra de negócio         → Entity
    clienteJpaEntity = clienteRepository.save(clienteJpaEntity);                                 // Spring Data direto       → Framework
    return clienteMapper.entityToDto(clienteJpaEntity);                                 // apresentação             → Presenter
}
```

> **Migrar é, basicamente, separar essas linhas em lugares diferentes.**

---

## 4. Por que o controller "vira outra coisa"

Na verdade, **ele não precisa virar outra coisa.** Existem duas leituras.

### Leitura pragmática (a mais comum em Java/Spring)

O `@RestController` **é** o Controller da camada de Interface Adapters.

- Ele **continua** com `ResponseEntity`, `@PreAuthorize`, `@Valid` e `*ControllerDoc`.
- O que muda é **quem ele chama**:
  - **Hoje** chama um `ClienteService` genérico, que recebe e devolve DTOs HTTP.
  - **Depois** chama um **use case específico**, que recebe e devolve objetos do core. O próprio controller converte o resultado para DTO usando o mapper web (MapStruct), e esse mapper faz o papel de **Presenter**.

### Leitura purista (comum nas aulas, que costumam usar TypeScript)

O `@RestController` é considerado "framework" e só repassa a chamada para uma classe `ClienteController` **em Java puro**, que monta gateway, use case e presenter:

```
@RestController (framework)  →  ClienteController (adapter, sem Spring)  →  UseCase
                                         ↓
                                   ClientePresenter
```

Isso existe para que a lógica de adaptação não dependa do Spring.

### O que realmente importa

Não é o nome da classe, e sim que **o use case não saiba nada de HTTP**.

Hoje o `ClienteService` importa `CriacaoClienteRequestDTO`. Se amanhã o cadastro chegar por uma fila SQS, um job batch ou um CLI, o service precisa mudar. Com um use case que recebe dados do domínio, **nada no core muda**: você só escreve outro adapter de entrada.

> **Recomendação:** usar a leitura pragmática, **a menos que o material do professor mostre explicitamente a purista.** Nesse caso, siga o material, porque é isso que vai ser avaliado.

---

## 5. Por que tirar o JPA das entidades

Não é só por purismo. O próprio código mostra os problemas.

### a) O JPA molda a entidade à imagem da tabela, e não do negócio

- `ClienteJpaEntity` precisa de **construtor vazio público** e de **setters em todos os campos**. Com isso, qualquer código pode deixar um clienteJpaEntity inválido (`clienteJpaEntity.setCpfCnpj("abc")`).
- `OrdemServico` tem como status uma `StatusOrdemServico`, que é **uma linha de tabela**. Por isso a regra de transição não cabe na entidade e foi parar num `switch` dentro de `TransicaoStatusOrdemServico`. Sem o JPA, o status vira um `enum` com as transições dentro dele, e a própria OS se protege.
- Classes como `ClienteVeiculoId`, `OrcamentoServicoId` e `ServicoItemId` são **chaves compostas de banco** que vazaram para o domínio.

### b) As regras de negócio ficam escondidas em callbacks de persistência

```java
// domain/Cliente.java
@PrePersist
private void prePersist() { dataCriacao = LocalDateTime.now(); }
```

E ao mesmo tempo:

```java
// service/ClienteService.java
clienteJpaEntity.setDataCriacao(LocalDateTime.now());
```

A regra "a data de criação é definida quando o clienteJpaEntity nasce" está **duplicada**, e uma das cópias **só roda se houver banco**.

### c) Regras duplicadas por falta de Value Objects

A validação de CPF/CNPJ (só dígitos, pontuação, 11 ou 14 caracteres) está copiada em `ClienteService.buscarPorDocumento` e em `OrdemServicoService.obterIdCliente`. Com um Value Object `CpfCnpj` que se valida no construtor, a regra fica num só lugar e **fica impossível existir um CPF inválido no sistema**.

### d) Testabilidade

Uma entidade pura é testada com `new Cliente(...)`, sem Spring, sem H2 e em milissegundos.

### e) A Regra de Dependência

Com `jakarta.persistence.*` dentro da entidade, **o círculo mais interno depende de um framework**, e isso quebra a regra da seção 2.

### O custo e como o MapStruct ajuda

Passam a existir **duas classes** para o mesmo conceito:

| Classe | Onde fica | Para quê |
|---|---|---|
| `ClienteJpaEntity` | core (entities) | Regras de negócio |
| `ClienteJpaEntity` | adapter de persistência | Mapear a tabela `clienteJpaEntity` |

O projeto já usa **MapStruct**, então esse mapeamento sai barato. A diferença é que hoje existe **um** tipo de mapper e depois vão existir **dois**:

| Mapper | Converte | Onde fica |
|---|---|---|
| **Web** (já existe) | DTO HTTP ↔ objetos do core | adapter web |
| **Persistência** (novo) | `ClienteJpaEntity` ↔ `ClienteJpaEntity` | adapter de persistência |

> Dica: com entidades ricas (sem setters públicos), o MapStruct precisa usar **construtor** ou **factory method** para criar a entidade de domínio. Configure isso com `@ObjectFactory` ou deixe o MapStruct usar o construtor completo.

---

## 6. Antes e depois: o fluxo de Cadastrar Cliente

### Antes

```
ClienteController ──► ClienteService ──► ClienteRepository (Spring Data)
     (DTO)              (DTO ↔ @Entity,        (@Entity Cliente)
                        regra, save)
```

### Depois

```
@RestController ClienteController                         (adapter web)
   │  converte DTO → parâmetros; chama o use case
   ▼
CadastrarClienteUseCase                                   (use case, Java puro)
   │  cria Cliente (entity) e chama ClienteGateway (interface do core)
   ▼
ClienteGatewayJpa implements ClienteGateway               (adapter de persistência)
   │  Cliente ↔ ClienteJpaEntity (MapStruct)
   ▼
ClienteRepository extends JpaRepository                   (framework)
```

### Código

```java
// ───────── core/clienteJpaEntity/domain (nenhum import de Spring ou Jakarta) ─────────
public record CpfCnpj(String valor) {
    public CpfCnpj {
        if (valor == null || valor.isBlank())
            throw new DocumentoInvalidoException("O CPF ou CNPJ deve ser informado");
        if (!valor.matches("[\\d.\\-/\\s]+"))
            throw new DocumentoInvalidoException("O documento contém caracteres inválidos");
        valor = valor.replaceAll("\\D", "");
        if (valor.length() != 11 && valor.length() != 14)
            throw new DocumentoInvalidoException("O documento deve possuir 11 dígitos para CPF ou 14 para CNPJ");
    }
}

public class Cliente {
    private final Integer id;
    private String nome;
    private CpfCnpj cpfCnpj;
    private String telefone;
    private String email;
    private final LocalDateTime dataCriacao;

    // usado pelo mapper de persistência para reconstruir um clienteJpaEntity existente
    public Cliente(Integer id, String nome, CpfCnpj cpfCnpj, String telefone,
                   String email, LocalDateTime dataCriacao) { ... }

    // regra de criação num só lugar
    public static Cliente novo(String nome, CpfCnpj doc, String telefone,
                               String email, LocalDateTime agora) {
        return new Cliente(null, nome, doc, telefone, email, agora);
    }

    public void alterarNome(String nome) { /* valida e altera */ }   // em vez de setters livres
    // getters...
}

// ───────── core/clienteJpaEntity/gateway ─────────
public interface ClienteGateway {          // o core declara do que PRECISA
    Cliente salvar(Cliente clienteJpaEntity);
    Optional<Cliente> buscarPorId(Integer id);
    Optional<Cliente> buscarPorDocumento(CpfCnpj documento);
}

// ───────── core/clienteJpaEntity/usecase ─────────
public class CadastrarClienteUseCase {
    private final ClienteGateway gateway;
    private final Clock clock;

    public CadastrarClienteUseCase(ClienteGateway gateway, Clock clock) {
        this.gateway = gateway;
        this.clock = clock;
    }

    public Cliente executar(String nome, String documento, String telefone, String email) {
        Cliente clienteJpaEntity = Cliente.novo(nome, new CpfCnpj(documento), telefone, email,
                                       LocalDateTime.now(clock));
        return gateway.salvar(clienteJpaEntity);
    }
}

// ───────── adapter/persistence ─────────
@Entity @Table(name = "clienteJpaEntity")
public class ClienteJpaEntity { /* a antiga domain/Cliente, com as anotações JPA */ }

@Mapper(componentModel = "spring")
public interface ClienteJpaMapper {
    ClienteJpaEntity toJpa(Cliente clienteJpaEntity);
    Cliente toDomain(ClienteJpaEntity entity);
}

@Component
class ClienteGatewayJpa implements ClienteGateway {
    private final ClienteRepository repository;   // o Spring Data que já existe
    private final ClienteJpaMapper mapper;

    public Cliente salvar(Cliente clienteJpaEntity) {
        return mapper.toDomain(repository.save(mapper.toJpa(clienteJpaEntity)));
    }
    // ...
}

// ───────── adapter/web ─────────
@RestController
@RequestMapping("/api/clienteJpaEntity")
@PreAuthorize("hasAnyRole('ADMIN', 'ATENDENTE')")
public class ClienteController implements ClienteControllerDoc {

    private final CadastrarClienteUseCase cadastrarCliente;
    private final ClienteWebMapper webMapper;           // o antigo ClienteMapper

    @PostMapping
    public ResponseEntity<CriacaoClienteResponseDTO> cadastrar(@Valid @RequestBody CriacaoClienteRequestDTO dto) {
        Cliente clienteJpaEntity = cadastrarCliente.executar(dto.nome(), dto.cpfCnpj(), dto.telefone(), dto.email());
        var response = webMapper.toCriacaoResponse(clienteJpaEntity);   // papel de "presenter"
        return ResponseEntity.created(URI.create("/api/clienteJpaEntity/" + response.id())).body(response);
    }
}

// ───────── infra/config ─────────
@Configuration
public class ClienteUseCaseConfig {
    @Bean
    CadastrarClienteUseCase cadastrarCliente(ClienteGateway gateway, Clock clock) {
        return new CadastrarClienteUseCase(gateway, clock);
    }
}
```

### Perguntas que sempre aparecem

**Por que `@Bean` e não `@Service` no use case?**
`@Service` é uma anotação do Spring, e colocá-la no core faz o core depender do framework. A `@Configuration` fica do lado de fora e liga as peças.

**Por que a interface do Gateway fica no core e não junto do JPA?**
É a **inversão de dependência** (o "D" do SOLID). Quem define o contrato é quem precisa dele (o use case), e a infraestrutura se adapta. Se a interface ficasse na persistência, o core passaria a depender da persistência.

**Para que o `Clock`?**
Para o teste controlar o "agora". Com `LocalDateTime.now()` direto, o teste não consegue garantir uma data exata. Com `Clock.fixed(...)`, consegue.

**E o `@Transactional`?**
O core não conhece o Spring, então a transação é aberta **fora** dele. As opções são:
- anotar com `@Transactional` o método do controller (ou de uma classe adapter) que chama o use case;
- criar um decorator `TransactionalUseCase` na camada de infra.

Use o `org.springframework.transaction.annotation.Transactional` do Spring em vez do `jakarta.transaction.Transactional`.

**E as exceções?**
As exceções de negócio (`TransicaoStatusInvalidaException`, `EstoqueInsuficienteException`...) ficam no **core**, sem nenhuma informação HTTP. O `GlobalExceptionHandler`, que fica no **adapter web**, traduz cada uma para 400, 404, 409 etc.

---

## 7. Estrutura de pacotes alvo

```
com.kap.mechanics_api
├── core/                                  ← sem Spring, sem JPA, sem Jakarta
│   ├── clienteJpaEntity/
│   │   ├── domain/        Cliente, exceções
│   │   ├── usecase/       CadastrarClienteUseCase, AtualizarClienteUseCase, ...
│   │   └── gateway/       ClienteGateway
│   ├── ordemservico/
│   │   ├── domain/        OrdemServico, StatusOrdemServico (enum com transições), HistoricoStatus
│   │   ├── usecase/       GerarOrdemServicoUseCase, TransicionarStatusOrdemServicoUseCase, ...
│   │   └── gateway/       OrdemServicoGateway
│   ├── orcamento/ ...
│   ├── estoque/ ...
│   └── shared/            CpfCnpj, Dinheiro, exceções base
├── adapter/
│   ├── web/               controllers, DTOs, mappers web, *ControllerDoc, GlobalExceptionHandler
│   └── persistence/       *JpaEntity, Spring Data repositories, *GatewayJpa, mappers JPA
└── infra/
    ├── config/            @Configuration com os @Bean dos use cases, Clock, OpenAPI
    └── security/          JWT, SecurityConfig, CustomUserDetailsService
```

### Para onde vai cada pacote atual

| Pacote atual | Destino |
|---|---|
| `domain/` | Divide em duas partes: **entidade pura** em `core/*/domain` e **`*JpaEntity`** em `adapter/persistence` |
| `service/` | Cada método vira um **use case**. As regras sobem para as **entidades** |
| `repository/` | `adapter/persistence`, **envolvido** por uma implementação de Gateway |
| `dto/` | `adapter/web` (continua igual) |
| `mapper/` | Os atuais vão para `adapter/web`. Os novos (JPA) ficam em `adapter/persistence` |
| `controller/`, `documentation/` | `adapter/web` |
| `exception/` | As exceções de negócio vão para o core. `GlobalExceptionHandler` vai para `adapter/web` |
| `enums/` | `core/*/domain` |
| `config/`, `security/` | `infra/` |

### Como garantir a regra: ArchUnit

Um teste automatizado que **falha o build** se alguém quebrar a Regra de Dependência:

```java
@AnalyzeClasses(packages = "com.kap.mechanics_api")
class ArquiteturaTest {

    @ArchTest
    static final ArchRule coreNaoDependeDeFora = noClasses()
            .that().resideInAPackage("..core..")
            .should().dependOnClassesThat()
            .resideInAnyPackage("..adapter..", "..infra..",
                                "org.springframework..", "jakarta.persistence..");
}
```

Esse teste também serve de **evidência para o avaliador**.

---

## 8. Como pensar ao migrar cada funcionalidade

### O checklist mental, linha por linha

Para cada linha de um service, pergunte:

1. **É regra da oficina?** (validação, transição, cálculo, invariante) → **Entity** ou **Value Object**
2. **É o passo a passo de uma ação?** (buscar, chamar a regra, salvar, acionar outro fluxo) → **Use Case**
3. **É tradução de formato?** (DTO, JSON, SQL, `Authentication`) → **Adapter**
4. **É configuração de ferramenta?** → **Framework / infra**

### A receita, por contexto

1. **Entity primeiro.** Crie a versão pura da entidade: tire as anotações, troque setters por métodos com significado (`aprovar()`, `transicionarPara()`) e extraia Value Objects. Depois procure nos services **toda regra que protege esse objeto** e traga para ela. Escreva testes unitários.
2. **Gateway pela necessidade.** Veja o que os use cases realmente usam do repositório e declare só isso na interface. **Não copie** os métodos do `JpaRepository`.
3. **Implementação do Gateway.** Renomeie a entidade antiga para `*JpaEntity`, reaproveite o `*Repository` existente e crie o mapper MapStruct de persistência.
4. **Um use case por método do service.** No use case sobra só a orquestração: buscar, chamar a entidade, salvar.
5. **Ligue o controller aos use cases.** O DTO e o mapper web ficam no controller.
6. **Apague o service antigo** e rode os testes de controller e de integração. Se o contrato HTTP não mudou, eles devem passar.

### Exemplo aplicado: a máquina de estados da OS

**Hoje** (no service):

```java
private Set<StatusOrdemServicoEnum> transicoesValidas(String statusAtual) {
    return switch (StatusOrdemServicoEnum.valueOf(statusAtual)) {
        case RECEBIDA -> Set.of(StatusOrdemServicoEnum.EM_DIAGNOSTICO);
        ...
    };
}
```

**Depois** (no domínio):

```java
public enum StatusOrdemServico {
    RECEBIDA, EM_DIAGNOSTICO, AGUARDANDO_APROVACAO, EM_EXECUCAO, FINALIZADA, ENTREGUE;

    public boolean podeIrPara(StatusOrdemServico destino) {
        return switch (this) {
            case RECEBIDA             -> destino == EM_DIAGNOSTICO;
            case EM_DIAGNOSTICO       -> destino == EM_EXECUCAO;
            case AGUARDANDO_APROVACAO -> destino == EM_DIAGNOSTICO;
            case EM_EXECUCAO          -> destino == FINALIZADA;
            case FINALIZADA           -> destino == ENTREGUE;
            case ENTREGUE             -> false;
        };
    }
}

public class OrdemServico {
    private StatusOrdemServico status;
    private final List<HistoricoStatus> historico;

    public void transicionarPara(StatusOrdemServico destino, LocalDateTime agora) {
        if (!status.podeIrPara(destino))
            throw new TransicaoStatusInvalidaException(status, destino);
        historicoAtual().encerrar(agora);
        historico.add(HistoricoStatus.abrir(destino, agora));
        this.status = destino;
    }
}
```

**E o use case orquestra** o que envolve outros contextos:

```java
public class TransicionarStatusOrdemServicoUseCase {
    public OrdemServico executar(Integer osId, StatusOrdemServico destino) {
        OrdemServico os = osGateway.buscarPorId(osId).orElseThrow(...);
        os.transicionarPara(destino, LocalDateTime.now(clock));

        if (destino == StatusOrdemServico.EM_EXECUCAO) {
            copiarItensDoOrcamento.executar(os);     // outro use case
            baixarEstoque.executar(os);              // outro use case
        }
        return osGateway.salvar(os);
    }
}
```

A tabela `status_ordem_servico` **continua existindo**, mas passa a ser detalhe do adapter de persistência, que traduz enum ↔ id. **Nenhuma migration do Flyway é necessária.**

---

## 9. Roteiro de migração do projeto

A migração é **incremental**, um contexto por vez e um PR por contexto, porque:

- os testes de integração e de controller validam o contrato HTTP a cada passo;
- o time trabalha em paralelo sem conflito;
- código antigo e novo convivem enquanto as `*JpaEntity` existirem.

### Fase 0: Preparação
1. **Confirmar o requisito no enunciado** (vocabulário, entregáveis, diagramas pedidos) e **como o professor apresenta Controller e Presenter** (pragmático ou purista).
2. **Registrar a decisão em um ADR** em `docs/architecture/`.
3. **Tirar um baseline:** `./mvnw verify` e anotar a cobertura do JaCoCo. A meta é não cair.
4. **Adicionar o ArchUnit** com as regras de camada, desativadas por enquanto.
5. **Combinar convenções com o time:** sufixos `UseCase`, `Gateway`, `GatewayJpa`, `JpaEntity`, `WebMapper`/`JpaMapper`, e onde fica o `@Transactional`.

### Fase 1: Base comum
6. **Mover as entidades JPA atuais** para `adapter/persistence/entity` e renomear para `*JpaEntity`. É uma refatoração mecânica feita pela IDE, que libera os nomes (`ClienteJpaEntity`, `OrdemServico`) para o domínio puro.
7. **Definir a fronteira transacional** (controller/adapter ou decorator) e trocar `jakarta.transaction.Transactional` pelo do Spring.
8. **Criar o bean de `Clock`** para substituir os `LocalDateTime.now()`.

### Fase 2: Piloto (Cliente e Veículo)
9. Migrar de ponta a ponta seguindo a receita da seção 8, com `CpfCnpj` como Value Object.
10. Rodar os testes de integração e de controller, que devem passar **sem alteração**. Os testes unitários de service viram **testes de use case** com mocks de gateway, sem Spring.
11. **Revisar com o time.** O piloto é o gabarito dos próximos contextos.

### Fase 3: Contextos de cadastro
12. **Usuário**, **Serviço** e **Item de Estoque**, na ordem que preferir, seguindo o gabarito.

### Fase 4: Núcleo de negócio (de baixo para cima nas dependências)
13. **Estoque / Movimentação:** a regra "estoque não pode ficar negativo" vai para o domínio, e a baixa vira `BaixarEstoqueDaOrdemServicoUseCase`.
14. **Orçamento:** `orcamento.aprovar()` e `orcamento.recusar()`, com as regras de "já respondido" no domínio.
15. **Ordem de Serviço:** máquina de estados no domínio (seção 8). O use case orquestra a cópia de itens e a baixa de estoque, o que elimina o acoplamento entre services e o `if (... != null)`.
16. **Consultas e relatórios** (listagem por clienteJpaEntity, tempo médio de execução): use cases de leitura. O service para de devolver DTO.

### Fase 5: Aspectos transversais
17. **Segurança:** o use case recebe `usuarioLogin` ou `usuarioId`, **nunca** `Authentication`. JWT e `SecurityConfig` ficam em `infra/security`.
18. **Exceções:** as de negócio ficam no core, sem HTTP. O `GlobalExceptionHandler` faz o mapeamento para status HTTP.

### Fase 6: Fechamento
19. **Ativar as regras do ArchUnit** e apagar os pacotes antigos (`service/`, `repository/` antigo, `mapper/` antigo).
20. **Conferir os testes:** testes unitários de domínio e de use case sem Spring, mais os testes de integração existentes. A cobertura precisa estar **maior ou igual** ao baseline.
21. **Atualizar a documentação:** diagrama de camadas no README, o ADR e um fluxo de exemplo mostrando como a requisição `PATCH /api/ordem-servico/{id}/status` atravessa as camadas.

---

## 10. Pontos de atenção

| Ponto | O que fazer |
|---|---|
| **Lazy loading do JPA** ao converter `*JpaEntity` → domínio fora da transação | Fazer a conversão **dentro** do `*GatewayJpa`, com a transação aberta, ou usar fetch join nas consultas necessárias |
| **MapStruct com entidades sem setters** | Usar construtor completo ou `@ObjectFactory` no mapper de persistência |
| **Relacionamentos entre agregados** (OS → Orçamento → Cliente) | No domínio, prefira **referenciar por ID** (`Integer orcamentoId`) em vez de carregar o objeto inteiro. Carregue o outro agregado pelo gateway quando o use case precisar |
| **Divergência de estilo no time** | Piloto como gabarito, mais o ArchUnit |
| **Consultas/relatórios** (ex.: `ExecucaoServicoProjection`) | Não precisam passar por entidade rica. Um gateway de leitura que devolve um record de saída é aceitável |
| **Teste do `@PrePersist`** | Ao mover a data de criação para `Cliente.novo(...)`, remova o callback para não haver duas fontes da verdade |

---

## 11. Glossário rápido

| Termo | Definição curta |
|---|---|
| **Regra de Dependência** | Os imports só apontam para dentro. O core não conhece frameworks |
| **Entity** | Objeto de negócio com identidade e regras que valem independentemente da aplicação |
| **Value Object** | Valor imutável, sem identidade, que se autovalida (`CpfCnpj`) |
| **Use Case** | Uma ação do usuário. Orquestra entidades e gateways |
| **Gateway** | Interface declarada pelo core para acessar algo externo (banco, API). Equivale à *porta de saída* da Arquitetura Hexagonal |
| **Controller** | Adapter de entrada: traduz a requisição para o use case |
| **Presenter** | Adapter de saída: traduz o resultado do use case para a resposta |
| **Inversão de Dependência** | O core define a interface e a infraestrutura a implementa. Assim a dependência aponta para dentro |
| **Adapter** | Qualquer classe que traduz entre o mundo externo e o core |
| **ArchUnit** | Biblioteca que testa regras de arquitetura como testes unitários |

---

### Referências para aprofundar

- Robert C. Martin, *Clean Architecture: A Craftsman's Guide to Software Structure and Design* (2017). Capítulos 22 ("The Clean Architecture") e 23 ("Presenters and Humble Objects").
- Robert C. Martin, artigo "The Clean Architecture" (blog.cleancoder.com, 2012).
- Alistair Cockburn, "Hexagonal Architecture" (Ports and Adapters), para comparar os vocabulários.
- Documentação do ArchUnit: https://www.archunit.org
- Documentação do MapStruct (seção sobre construtores e `@ObjectFactory`): https://mapstruct.org
