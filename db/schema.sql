-- Schema: comissões e tarefas
-- Ver docs/modelo-de-dados.md para o desenho completo do modelo.
--
-- Login usa o Supabase Auth (auth.users), não uma senha própria.
-- "perfis" guarda só os dados de exibição (nome, papel) de cada usuário
-- interno logado, ligados 1:1 ao auth.users.

create extension if not exists "pgcrypto";

create table perfis (
    id     uuid primary key references auth.users(id) on delete cascade,
    nome   text not null,
    papel  text not null default 'admin' check (papel in ('admin', 'cobranca'))
);

-- lê o papel do usuário logado sem disparar recursão de RLS em perfis
-- (usada dentro das próprias políticas de acesso abaixo)
create or replace function public.current_papel()
returns text
language sql
security definer
set search_path = public
as $$
  select papel from perfis where id = auth.uid();
$$;

-- cria o perfil automaticamente quando alguém é cadastrado no Auth
create or replace function public.handle_new_user()
returns trigger as $$
begin
  insert into public.perfis (id, nome)
  values (new.id, coalesce(new.raw_user_meta_data->>'nome', split_part(new.email, '@', 1)));
  return new;
end;
$$ language plpgsql security definer set search_path = public;

create trigger on_auth_user_created
    after insert on auth.users
    for each row execute procedure public.handle_new_user();

create table vendedores (
    id          uuid primary key default gen_random_uuid(),
    nome        text not null,
    contato     text,
    ativo       boolean not null default true,
    criado_em   timestamptz not null default now()
);

create table comissoes (
    id            uuid primary key default gen_random_uuid(),
    vendedor_id   uuid not null references vendedores(id),
    cliente_nome  text not null,
    valor         numeric(12,2) not null,
    situacao      text not null default 'pendente' check (situacao in ('pago', 'pendente')),
    data          date not null,
    colaborador   text check (colaborador in ('Julio', 'Matheus', 'Cícero', 'Gabriel', 'Kayan', 'Edson')),
    valor_seguro         numeric(12,2),
    percentual_comissao  numeric(5,2),
    percentual_vendedor  numeric(5,2),
    criado_em     timestamptz not null default now()
);

create index idx_comissoes_vendedor on comissoes(vendedor_id);

create table tarefas (
    id             uuid primary key default gen_random_uuid(),
    responsavel_id uuid not null references perfis(id),
    descricao      text not null,
    data           date not null,
    concluida      boolean not null default false,
    arquivada      boolean not null default false,
    arquivada_em   timestamptz,
    criado_em      timestamptz not null default now()
);

create index idx_tarefas_responsavel on tarefas(responsavel_id);
create index idx_tarefas_data on tarefas(data);

-- Cobrança: cliente que paga em parcelas (boleto/pix), com parcelas
-- geradas mensalmente. Reagendar só edita a data da parcela, nunca
-- cria uma nova.
create table cobranca_clientes (
    id            uuid primary key default gen_random_uuid(),
    nome          text not null,
    forma         text not null default 'Boleto seguradora' check (forma in ('Boleto seguradora', 'Boleto corretora', 'Pix')),
    observacoes   text not null default '',
    seguradora    text check (seguradora in ('Porto', 'Yelum', 'Tokio', 'Allianz', 'HDI', 'Zurich', 'Bradesco', 'Mapfre', 'Suhai', 'Allseg')),
    cpf           text,
    corretor      text check (corretor in ('Eric', 'Sena')),
    criado_em     timestamptz not null default now()
);

create table parcelas (
    id              uuid primary key default gen_random_uuid(),
    cliente_id      uuid not null references cobranca_clientes(id) on delete cascade,
    numero          int not null,
    valor           numeric(12,2) not null,
    data            date not null,
    status          text not null default 'pendente' check (status in ('pendente', 'paga')),
    data_pagamento  date,
    criado_em       timestamptz not null default now()
);

create index idx_parcelas_cliente on parcelas(cliente_id);
create index idx_parcelas_data on parcelas(data);

-- CRM: negócios (dois funis — seguro novo e renovação), com cotações em
-- PDF e histórico de atividades por negócio. `estagio` é a etapa do
-- funil; `status` é independente (aberto/ganho/perdido), igual ao
-- Pipedrive — um negócio pode ser marcado ganho/perdido de qualquer
-- etapa, sem precisar mover de coluna antes.
create table negocios (
    id           uuid primary key default gen_random_uuid(),
    titulo       text not null,
    cliente_nome text not null,
    email        text,
    telefone     text,
    tipo        text not null check (tipo in ('novo', 'renovacao')),
    estagio     text not null,
    status      text not null default 'aberto' check (status in ('aberto', 'ganho', 'perdido')),
    valor       numeric(12,2),
    criado_em   timestamptz not null default now(),
    constraint estagio_valido check (
        (tipo = 'novo' and estagio in ('Pedido de cotação', 'Cotação Realizada', 'Proposta Apresentada', 'Follow Up', 'Negócio Fechado'))
        or
        (tipo = 'renovacao' and estagio in ('Pedido de renovação', 'Renovação Realizada', 'Proposta Apresentada', 'Follow Up', 'Negócio Fechado'))
    )
);

create index idx_negocios_tipo on negocios(tipo);

create table cotacoes (
    id            uuid primary key default gen_random_uuid(),
    negocio_id    uuid not null references negocios(id) on delete cascade,
    arquivo_path  text not null,
    nome_arquivo  text not null,
    criado_em     timestamptz not null default now()
);

create index idx_cotacoes_negocio on cotacoes(negocio_id);

create table atividades (
    id            uuid primary key default gen_random_uuid(),
    negocio_id    uuid not null references negocios(id) on delete cascade,
    autor_id      uuid references perfis(id),
    descricao     text not null,
    data_agendada date not null default current_date,
    concluida     boolean not null default false,
    criado_em     timestamptz not null default now()
);

create index idx_atividades_negocio on atividades(negocio_id);
create index idx_atividades_data on atividades(data_agendada);

-- bucket privado pra guardar os PDFs de cotação
insert into storage.buckets (id, name, public)
values ('cotacoes', 'cotacoes', false)
on conflict (id) do nothing;

-- Processos: base de documentos/processos internos da empresa, em
-- hierarquia (páginas e subpáginas), igual ao Notion. `parent_id` nulo
-- é página de raiz; apagar uma página apaga as subpáginas dela junto.
create table processos (
    id          uuid primary key default gen_random_uuid(),
    titulo      text not null default 'Sem título',
    conteudo    text not null default '',
    parent_id   uuid references processos(id) on delete cascade,
    ordem       int not null default 0,
    criado_em   timestamptz not null default now()
);

create index idx_processos_parent on processos(parent_id);

-- RLS: comissões, tarefas e vendedores são só para `admin`. Cobrança
-- (cliente + parcelas) é para qualquer usuário logado, admin ou
-- `cobranca` — hoje isso é Eric, Pedro (admin) e Thais (cobranca).
alter table perfis enable row level security;
alter table vendedores enable row level security;
alter table comissoes enable row level security;
alter table tarefas enable row level security;
alter table cobranca_clientes enable row level security;
alter table parcelas enable row level security;

create policy "equipe interna le perfis" on perfis
    for select using (auth.uid() is not null);

create policy "admin acessa vendedores" on vendedores
    for all using (current_papel() = 'admin') with check (current_papel() = 'admin');

create policy "admin acessa comissoes" on comissoes
    for all using (current_papel() = 'admin') with check (current_papel() = 'admin');

create policy "admin acessa tarefas" on tarefas
    for all using (current_papel() = 'admin') with check (current_papel() = 'admin');

create policy "equipe interna acessa cobranca_clientes" on cobranca_clientes
    for all using (auth.uid() is not null) with check (auth.uid() is not null);

create policy "equipe interna acessa parcelas" on parcelas
    for all using (auth.uid() is not null) with check (auth.uid() is not null);

alter table negocios enable row level security;
alter table cotacoes enable row level security;
alter table atividades enable row level security;

create policy "admin acessa negocios" on negocios
    for all using (current_papel() = 'admin') with check (current_papel() = 'admin');

create policy "admin acessa cotacoes" on cotacoes
    for all using (current_papel() = 'admin') with check (current_papel() = 'admin');

create policy "admin acessa atividades" on atividades
    for all using (current_papel() = 'admin') with check (current_papel() = 'admin');

create policy "admin acessa bucket cotacoes" on storage.objects
    for all using (bucket_id = 'cotacoes' and current_papel() = 'admin')
    with check (bucket_id = 'cotacoes' and current_papel() = 'admin');

alter table processos enable row level security;

create policy "admin acessa processos" on processos
    for all using (current_papel() = 'admin') with check (current_papel() = 'admin');

-- Sinistros: controle de sinistros/reparos abertos com as seguradoras.
-- Mesmo nível de acesso de cobrança (qualquer usuário logado). `finalizado`
-- marca que o caso foi resolvido; `arquivado` tira da fila ativa mas
-- mantém o registro histórico (consulta via "Ver arquivados").
create table sinistros (
    id            uuid primary key default gen_random_uuid(),
    nome          text not null,
    numero        text not null default '',
    tipo          text check (tipo in ('Sinistro', 'Vidros, faróis, lanternas e retrovisores', 'Pequenos reparos', 'Proteção de rodas e pneus')),
    seguradora    text check (seguradora in ('Porto', 'Yelum', 'Tokio', 'Allianz', 'HDI', 'Zurich', 'Bradesco', 'Mapfre', 'Suhai', 'Allseg')),
    observacoes   text not null default '',
    finalizado    boolean not null default false,
    arquivado     boolean not null default false,
    arquivado_em  timestamptz,
    criado_em     timestamptz not null default now()
);

alter table sinistros enable row level security;

create policy "equipe interna acessa sinistros" on sinistros
    for all using (auth.uid() is not null) with check (auth.uid() is not null);

-- Status do sinistro: histórico (nunca sobrescreve) de atualizações sobre o
-- andamento do processo, cada uma com autor e data/hora de quando foi
-- escrita. Substitui o campo único `observacoes` na tela.
create table sinistro_atualizacoes (
    id           uuid primary key default gen_random_uuid(),
    sinistro_id  uuid not null references sinistros(id) on delete cascade,
    autor_id     uuid references perfis(id),
    texto        text not null,
    criado_em    timestamptz not null default now()
);

create index idx_sinistro_atualizacoes_sinistro on sinistro_atualizacoes(sinistro_id);

alter table sinistro_atualizacoes enable row level security;

create policy "equipe interna acessa sinistro_atualizacoes" on sinistro_atualizacoes
    for all using (auth.uid() is not null) with check (auth.uid() is not null);

-- Log de exclusão de Cobrança: guarda uma cópia (jsonb, foto de todas as
-- colunas no momento) de todo cliente/parcela apagado, pra dar pra ver
-- "quem sumiu e quando" sem precisar de SQL direto no banco — e pra ter
-- como recuperar manualmente se alguém excluir sem querer. É só leitura
-- pra equipe; a gravação é feita pela trigger (roda com privilégio de
-- dono da função, não do usuário, então nem dá pra forjar/editar via API).
create table cobranca_clientes_excluidos (
    id           uuid primary key default gen_random_uuid(),
    cliente_id   uuid not null,
    dados        jsonb not null,
    excluido_em  timestamptz not null default now(),
    excluido_por uuid references perfis(id)
);

create table parcelas_excluidas (
    id           uuid primary key default gen_random_uuid(),
    parcela_id   uuid not null,
    cliente_id   uuid,
    dados        jsonb not null,
    excluido_em  timestamptz not null default now(),
    excluido_por uuid references perfis(id)
);

create index idx_cobranca_clientes_excluidos_cliente on cobranca_clientes_excluidos(cliente_id);
create index idx_parcelas_excluidas_cliente on parcelas_excluidas(cliente_id);

create or replace function public.log_exclusao_cobranca_cliente()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into cobranca_clientes_excluidos (cliente_id, dados, excluido_por)
  values (old.id, to_jsonb(old), auth.uid());
  return old;
end;
$$;

create trigger trg_log_exclusao_cobranca_cliente
before delete on cobranca_clientes
for each row execute function public.log_exclusao_cobranca_cliente();

create or replace function public.log_exclusao_parcela()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into parcelas_excluidas (parcela_id, cliente_id, dados, excluido_por)
  values (old.id, old.cliente_id, to_jsonb(old), auth.uid());
  return old;
end;
$$;

create trigger trg_log_exclusao_parcela
before delete on parcelas
for each row execute function public.log_exclusao_parcela();

alter table cobranca_clientes_excluidos enable row level security;
alter table parcelas_excluidas enable row level security;

create policy "equipe interna le exclusoes de cobranca_clientes" on cobranca_clientes_excluidos
    for select using (auth.uid() is not null);

create policy "equipe interna le exclusoes de parcelas" on parcelas_excluidas
    for select using (auth.uid() is not null);
