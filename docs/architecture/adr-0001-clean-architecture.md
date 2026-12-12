# ADR-0001: Adoção de Clean Architecture

- **Status:** aceita (migração concluída em 2026-10-27)
- **Contexto:** a API nasceu em MVC (`controller`/`service`/`repository`/`dto`), com regras de negócio acopladas a entidades JPA, DTOs e Spring. Isso dificultava testar as regras isoladamente e trocar detalhes de infraestrutura.

## Decisão
Organizar o código em três blocos, com dependências apontando para o `core`:

| Bloco | Conteúdo | Pode depender de |
|---|---|---|
| `core/<contexto>` | `domain`, `gateway` (portas), `usecase` | só do próprio core (sem Spring, JPA, jakarta) |
| `adapter/web`, `adapter/persistence` | controllers, DTOs, mappers, gateways JPA, entities, repositories | `core` |
| `infra` | beans dos casos de uso, segurança/JWT, OpenAPI, `GlobalExceptionHandler` | tudo |

Regras adotadas:
- Contextos se referenciam por id; um caso de uso só chama o de outro contexto para executar uma ação, e lê dados por gateway.
- `web` não conhece `persistence` (e vice-versa); `adapter` não conhece `infra`.
- Portas estreitas por consumidor (ex.: `AtendenteGateway`, `ResponsavelMovimentacaoGateway`), implementadas pelo `UsuarioJpaGateway`.
- Login é o caso de uso `AutenticarUsuarioUseCase`, com a porta `AutenticacaoGateway` implementada em `infra/security` sobre Spring Security + JWT.
- Controllers carregam `@Transactional`; os casos de uso são POJOs.

## Consequências
- Regras de negócio testáveis sem Spring; adapters testados com `@DataJpaTest`/`@WebMvcTest`.
- Mais classes (mappers domínio↔entity↔DTO) em troca de isolamento.
- As regras de dependência são garantidas pelo `ArquiteturaTest` (ArchUnit) e quebram o build ao serem violadas.
