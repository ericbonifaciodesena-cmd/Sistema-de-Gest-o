# Modelo de dados — Comissões, Tarefas, Cobrança e CRM

Escopo desta fase: **comissões**, **tarefas**, **cobrança** e **CRM**
(negócios). O cliente da comissão e o cliente de cobrança continuam sendo
cadastros próprios, simples — só o CRM tem o conceito completo de negócio
com funil, status e histórico, no lugar do Pipedrive.

## Entidades

### Perfil (equipe interna, com login)
Pessoas que operam o sistema: cadastram comissões e gerenciam tarefas.
Login é feito pelo Supabase Auth (e-mail/senha) — não guardamos senha
própria. `perfis` é só o complemento de exibição (nome, papel), ligado
1:1 ao usuário do Auth pelo mesmo `id`. Hoje são duas pessoas (Eric e
Pedro), mas o campo `papel` já existe para diferenciar permissões no
futuro se necessário. Um gatilho cria a linha em `perfis`
automaticamente quando alguém é cadastrado no Auth.

| Campo | Tipo | Observação |
|-------|------|------------|
| id    | uuid | mesmo id do `auth.users` (chave primária e estrangeira) |
| nome  | text | preenchido a partir do e-mail no cadastro, editável depois |
| papel | text | `admin` (por enquanto todos são admin) |

### Vendedor (parceiro, sem login)
Vendedores parceiros que recebem comissão. Não acessam o sistema — são só
um cadastro mantido pela equipe interna.

| Campo     | Tipo      | Observação |
|-----------|-----------|------------|
| id        | uuid      | chave primária |
| nome      | text      | ex: "Tanaka Schappo" |
| contato   | text      | telefone/e-mail, opcional |
| ativo     | boolean   | permite "desativar" sem apagar histórico |
| criado_em | timestamp | |

### Comissão
Uma linha por venda/cliente dentro da seção de um vendedor, igual à planilha
atual.

| Campo         | Tipo         | Observação |
|---------------|--------------|------------|
| id            | uuid         | chave primária |
| vendedor_id   | uuid (FK)    | → Vendedor |
| cliente_nome  | text         | texto livre por enquanto |
| valor         | numeric(12,2)| pode ser negativo (estornos, como na planilha) |
| situacao      | text         | `pago` \| `pendente` |
| data          | date         | |
| colaborador   | text         | opcional — quem na equipe do vendedor fechou essa venda; opções variam por vendedor: Cerol Car (`Julio`, `Matheus`, `Cícero`, `Gabriel`, `Kayan`), Rota 407 (`Edson`, `Matheus`) |
| valor_seguro         | numeric(12,2) | opcional — Prêmio Total do seguro/apólice dessa venda |
| percentual_comissao  | numeric(5,2)  | opcional — % de comissão sobre o Prêmio Líquido |
| percentual_vendedor  | numeric(5,2)  | opcional — % da comissão líquida que fica com o vendedor (contratos podem ser meio a meio ou outra divisão) |
| criado_em     | timestamp    | |

O "Total Transferido" por vendedor (soma dos pagos) é calculado por consulta,
não é um campo armazenado.

`colaborador`, `valor_seguro`, `percentual_comissao` e `percentual_vendedor`
foram adicionados depois que o sistema já estava em uso — por isso são
opcionais (aceitam vazio/nulo). Comissões lançadas antes disso aparecem no
app como "não informado" até alguém preencher.

Os três últimos campos existem para montar o "cartão de comissão": uma tela
com os valores já preenchidos, no mesmo formato da planilha que já era usada
para mandar pro vendedor. A conta segue sempre a mesma fórmula (IOF e
imposto são taxas fixas, não ficam salvas por comissão):

```
Prêmio Líquido   = Prêmio Total / (1 + 7,38%)         [IOF fixo]
Comissão Bruta   = Prêmio Líquido × percentual_comissao
Comissão Líquida = Comissão Bruta × (1 − 14%)          [imposto fixo]
Valor final       = Comissão Líquida × percentual_vendedor
```

O campo `valor` continua sendo o valor final da comissão, preenchido
manualmente na tabela — o cartão só calcula e mostra o `Valor final`, com um
botão para copiá-lo para o `valor` da linha quando quiser.

### Tarefa
Tarefas da equipe interna, com data real — o quadro semanal (Seg. a Sex.)
é uma visão que agrupa as tarefas da semana atual pelo dia da semana da
sua data. Concluir uma tarefa não a apaga; "arquivar" só marca os campos
abaixo, e o histórico é a mesma tabela filtrada por `arquivada = true`.

| Campo         | Tipo      | Observação |
|---------------|-----------|------------|
| id            | uuid      | chave primária |
| responsavel_id| uuid (FK) | → Perfil (sempre equipe interna) |
| descricao     | text      | |
| data          | date      | data da tarefa |
| concluida     | boolean   | default false |
| arquivada     | boolean   | default false |
| arquivada_em  | timestamp | nulo até ser arquivada |
| criado_em     | timestamp | |

### Cliente de cobrança
Cliente que paga em parcelas (boleto ou pix). Cadastro simples e próprio
dessa área — não é o mesmo cadastro de Vendedor nem depende do CRM.

| Campo       | Tipo | Observação |
|-------------|------|------------|
| id          | uuid | chave primária |
| nome        | text | |
| forma       | text | `Boleto seguradora` \| `Boleto corretora` \| `Pix` — editável a qualquer momento |
| observacoes | text | texto livre, editável a qualquer momento |
| seguradora  | text | opcional — Porto, Yelum, Tokio, Allianz, HDI, Zurich, Bradesco, Mapfre, Suhai ou Allseg |
| cpf         | text | opcional |
| corretor    | text | opcional — `Eric` \| `Sena` |
| criado_em   | timestamp | |

`seguradora`, `cpf` e `corretor` foram adicionados depois que o sistema já
estava em uso — por isso são opcionais (aceitam vazio/nulo). Clientes
cadastrados antes disso aparecem no app como "não informado" nesses campos
até alguém preencher.

### Parcela
Uma parcela de um cliente de cobrança. Todas as parcelas de um cliente são
geradas de uma vez (mensal, mesmo dia do mês, a partir da data inicial) ao
cadastrar o cliente — não há criação de parcela nova depois disso.
**Reagendar** (ex: cliente não pagou, novo boleto sai numa data diferente)
só edita o campo `data` da parcela existente, nunca cria outra.

| Campo          | Tipo          | Observação |
|----------------|---------------|------------|
| id             | uuid          | chave primária |
| cliente_id     | uuid (FK)     | → Cliente de cobrança |
| numero         | int           | 1, 2, 3... |
| valor          | numeric(12,2) | |
| data           | date          | vencimento (editável = reagendamento) |
| status         | text          | `pendente` \| `paga` |
| data_pagamento | date          | preenchida ao marcar como paga |
| criado_em      | timestamp     | |

A fila de cobrança (quem cobrar, ordenado por vencimento) é uma consulta:
para cada cliente, a parcela `pendente` de menor data. Marcar "cobrado e
pago" só muda o status dessa parcela — a próxima parcela pendente (já
existe, criada junto com as outras) aparece sozinha na fila depois.

### Negócio (CRM)
Substitui o Pipedrive. Dois funis (`tipo`): **novo** seguro ou
**renovação** — cada um com suas próprias etapas. `estagio` é a etapa do
funil; `status` é **independente do estágio**, igual ao Pipedrive: um
negócio pode ser marcado `ganho` ou `perdido` a partir de qualquer etapa,
sem precisar mover de coluna antes.

| Campo        | Tipo          | Observação |
|--------------|---------------|------------|
| id           | uuid          | chave primária |
| titulo       | text          | título do negócio (ex: "Seguro Auto — Fulano") |
| cliente_nome | text          | pessoa vinculada ao negócio |
| email        | text          | opcional |
| telefone     | text          | opcional |
| tipo         | text          | `novo` \| `renovacao` |
| estagio      | text          | ver etapas abaixo, validado por `tipo` |
| status       | text          | `aberto` \| `ganho` \| `perdido` |
| valor        | numeric(12,2) | opcional |
| criado_em    | timestamp     | |

Etapas do funil **novo**: Pedido de cotação → Cotação Realizada → Proposta
Apresentada → Follow Up → Negócio Fechado.
Etapas do funil **renovação**: Pedido de renovação → Renovação Realizada →
Proposta Apresentada → Follow Up → Negócio Fechado.
(Um `check` no banco garante que o estágio bate com o tipo do negócio.)

### Cotação (PDF)
Arquivo de cotação anexado a um negócio. O arquivo em si fica no Storage
do Supabase (bucket privado `cotacoes`, só admin acessa); esta tabela só
guarda a referência.

| Campo        | Tipo      | Observação |
|--------------|-----------|------------|
| id           | uuid      | chave primária |
| negocio_id   | uuid (FK) | → Negócio |
| arquivo_path | text      | caminho no bucket `cotacoes` |
| nome_arquivo | text      | nome original do PDF |
| criado_em    | timestamp | |

### Atividade
Interação (ligação, e-mail, reunião, observação) por negócio, com data —
pode ser registrada pra hoje (uma nota) ou agendada pra uma data futura
(um lembrete), igual às atividades do Pipedrive.

| Campo         | Tipo      | Observação |
|---------------|-----------|------------|
| id            | uuid      | chave primária |
| negocio_id    | uuid (FK) | → Negócio |
| autor_id      | uuid (FK) | → Perfil, quem registrou |
| descricao     | text      | |
| data_agendada | date      | hoje (nota) ou uma data futura (agendada) |
| concluida     | boolean   | marca quando a atividade agendada foi feita |
| criado_em     | timestamp | |

### Processo (base de documentos internos)
Documentos e processos internos da empresa, organizados em páginas e
subpáginas — igual ao Notion. `parent_id` nulo é página de raiz; apagar
uma página apaga as subpáginas dela junto (cascade).

| Campo      | Tipo      | Observação |
|------------|-----------|------------|
| id         | uuid      | chave primária |
| titulo     | text      | |
| conteudo   | text      | texto livre (anotações, procedimento, etc.) |
| parent_id  | uuid (FK) | → Processo (a própria tabela); nulo = página de raiz |
| ordem      | int       | ordem de exibição entre irmãos |
| criado_em  | timestamp | |

Só `admin` acessa (mesma regra de Comissões/Tarefas/CRM) — a Thais
(papel `cobranca`) não vê essa aba.

### Sinistro
Controle de sinistros e reparos abertos com as seguradoras (vidros,
pequenos reparos, proteção de rodas e pneus, etc.). `finalizado` marca
que o caso foi resolvido; a partir daí dá pra arquivar (`arquivado`),
que tira da fila ativa mas mantém o registro para consulta histórica.

| Campo         | Tipo      | Observação |
|---------------|-----------|------------|
| id            | uuid      | chave primária |
| nome          | text      | nome do cliente |
| numero        | text      | número do sinistro |
| tipo          | text      | Sinistro / Vidros, faróis, lanternas e retrovisores / Pequenos reparos / Proteção de rodas e pneus |
| seguradora    | text      | mesma lista de seguradoras de Cobrança |
| observacoes   | text      | não usado mais na tela — substituído pelo histórico de Status (Sinistro de atualização) |
| finalizado    | boolean   | |
| arquivado     | boolean   | |
| arquivado_em  | timestamp | |
| criado_em     | timestamp | |

Mesma regra de acesso de Cobrança: qualquer usuário autenticado.

### Sinistro de atualização (Status)
Histórico de atualizações sobre o andamento de um sinistro — cada
atualização é um registro novo (nunca sobrescreve a anterior), com
autor e data/hora de quando foi escrita. É o que aparece como "Status"
ao abrir um sinistro, e a mais recente aparece resumida no painel
principal da fila.

| Campo        | Tipo      | Observação |
|--------------|-----------|------------|
| id           | uuid      | chave primária |
| sinistro_id  | uuid (FK) | → Sinistro |
| autor_id     | uuid (FK) | → Perfil, quem escreveu |
| texto        | text      | |
| criado_em    | timestamp | data/hora exibida junto do texto |

Mesma regra de acesso de Sinistro: qualquer usuário autenticado.

### Cobrança excluído / Parcela excluída (log de auditoria)
Toda exclusão de cliente de cobrança ou parcela é automaticamente copiada
pra essas tabelas por uma trigger (`dados` guarda uma foto em jsonb da
linha inteira no momento em que foi apagada) — assim dá pra ver "quem
sumiu e quando" direto na aba Cobranças ("Ver excluídos"), sem precisar
rodar SQL, e dá pra recuperar manualmente se alguém excluir sem querer.
É só leitura pela API; só a trigger grava (roda como dona da função).

| Campo        | Tipo      | Observação |
|--------------|-----------|------------|
| id           | uuid      | chave primária do log |
| cliente_id / parcela_id | uuid | id original (a linha não existe mais na tabela de origem) |
| dados        | jsonb     | todas as colunas da linha excluída |
| excluido_em  | timestamp | |
| excluido_por | uuid (FK) | → Perfil, quem executou o delete |

Mesma regra de acesso de Cobrança: qualquer usuário autenticado (só leitura).

## Relacionamentos

```
Perfil 1 ── N Tarefa                  (responsavel_id)
Vendedor 1 ── N Comissão              (vendedor_id)
Cliente de cobrança 1 ── N Parcela    (cliente_id)
Negócio 1 ── N Cotação                (negocio_id)
Processo 1 ── N Processo              (parent_id, subpáginas)
Negócio 1 ── N Atividade              (negocio_id)
Perfil 1 ── N Atividade               (autor_id)
Sinistro 1 ── N Sinistro de atualização (sinistro_id)
Perfil 1 ── N Sinistro de atualização   (autor_id)
```

Perfil, Vendedor, Cliente de cobrança e Negócio não se relacionam entre si
nesta fase — são cadastros de pessoas/registros com papéis totalmente
diferentes. Acesso é protegido por Row Level Security:
- **Comissões, Tarefas, Vendedores, CRM (negócios/cotações/atividades) e
  Processos**: só usuários com papel `admin` (Eric e Pedro)
- **Cobrança e Sinistros**: qualquer usuário autenticado, `admin` ou
  `cobranca` (inclui a Thais)

## Fora do escopo desta fase

- Ligar o CRM aos clientes de Comissão/Cobrança (hoje são cadastros
  separados) — pode fazer sentido unificar numa fase futura
- Tarefas atribuídas a vendedores/parceiros — hoje só equipe interna
- Permissões mais granulares que admin/cobranca
- Backup manual (exportar/importar `.json`) do protótipo — não é mais
  necessário, o banco real (Supabase) já tem backup automático
