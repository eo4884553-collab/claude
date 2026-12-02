-- Piquinzada PMO — schema do Supabase
-- Rode este arquivo inteiro no painel do Supabase em SQL Editor > New query > Run.
-- Pode rodar de novo com seguranca (usa "if not exists" / "or replace" onde da).

-- ============================================================
-- 1) PERFIS (um por usuario autenticado)
-- ============================================================
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text not null,
  role text not null default 'convidado' check (role in ('admin','convidado')),
  status text not null default 'pending' check (status in ('pending','approved','rejected')),
  created_at timestamptz not null default now()
);

alter table public.profiles enable row level security;

-- qualquer usuario logado pode ver a lista de perfis (precisa pra tela de admin
-- funcionar, e pra qualquer um ver quem mais tem acesso). Nao expõe senha nem
-- nada sensivel — so email/role/status.
drop policy if exists "profiles_select_authenticated" on public.profiles;
create policy "profiles_select_authenticated" on public.profiles
  for select using (auth.role() = 'authenticated');

-- ninguem atualiza profiles direto pelo cliente — aprovar/rejeitar/trocar papel
-- passa SEMPRE pela funcao admin_update_profile() abaixo, que confere que quem
-- esta chamando e admin antes de aplicar. Sem policy de update = update bloqueado.

-- ============================================================
-- 2) ESTADO DO PROJETO (uma linha só — os dados do app, iguais ao "state" do front)
-- ============================================================
create table if not exists public.project_state (
  id text primary key default 'main',
  data jsonb not null default '{}'::jsonb,
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id)
);

insert into public.project_state (id, data)
  values ('main', '{}'::jsonb)
  on conflict (id) do nothing;

alter table public.project_state enable row level security;

-- le quem estiver aprovado (admin OU convidado)
drop policy if exists "project_state_select_approved" on public.project_state;
create policy "project_state_select_approved" on public.project_state
  for select using (
    exists (
      select 1 from public.profiles p
      where p.id = auth.uid() and p.status = 'approved'
    )
  );

-- so admin aprovado grava
drop policy if exists "project_state_update_admin" on public.project_state;
create policy "project_state_update_admin" on public.project_state
  for update using (
    exists (
      select 1 from public.profiles p
      where p.id = auth.uid() and p.status = 'approved' and p.role = 'admin'
    )
  );

-- ============================================================
-- 3) NOVO CADASTRO -> cria perfil pendente automaticamente
-- ============================================================
create or replace function public.handle_new_user()
returns trigger
language plpgsql
security definer set search_path = public
as $$
begin
  insert into public.profiles (id, email, role, status)
  values (new.id, new.email, 'convidado', 'pending')
  on conflict (id) do nothing;
  return new;
end;
$$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ============================================================
-- 4) ACOES DE ADMIN (aprovar/rejeitar/trocar papel) — via funcao, nao via UPDATE direto
-- ============================================================
create or replace function public.admin_update_profile(
  target_id uuid,
  new_status text,
  new_role text
)
returns void
language plpgsql
security definer set search_path = public
as $$
begin
  if not exists (
    select 1 from public.profiles
    where id = auth.uid() and role = 'admin' and status = 'approved'
  ) then
    raise exception 'Apenas administradores aprovados podem alterar usuários.';
  end if;

  if new_status not in ('pending','approved','rejected') then
    raise exception 'status inválido';
  end if;
  if new_role not in ('admin','convidado') then
    raise exception 'role inválido';
  end if;

  update public.profiles
    set status = new_status, role = new_role
    where id = target_id;
end;
$$;

-- ============================================================
-- 5) BOOTSTRAP DO PRIMEIRO ADMIN
-- ============================================================
-- Nao existe admin nenhum logo apos rodar este schema — o 1º usuario que se
-- cadastrar no app tambem cai como 'convidado'/'pending' (ninguem pra aprovar
-- ele ainda). Depois de cadastrar o PRIMEIRO usuario (o dono do projeto) pelo
-- app, rode isto AQUI no SQL Editor, trocando o e-mail:
--
--   update public.profiles
--     set role = 'admin', status = 'approved'
--     where email = 'seu-email@exemplo.com';
--
-- Depois disso, esse usuario ja consegue aprovar todo mundo direto pela tela
-- "Usuários" do app — nao precisa mais mexer no SQL Editor.

-- ============================================================
-- 6) OUTROS PROJETOS/EVENTOS (mesma estrutura, dados separados)
-- ============================================================
-- Cada linha aqui é um "board" separado dentro do mesmo app (aparece no
-- seletor do topo, ao lado do nome do evento). As politicas de RLS acima ja
-- valem pra qualquer id (nao precisa mexer nelas). Depois de rodar o INSERT
-- abaixo, adicione o mesmo id em webapp/lib/projects.js e publique de novo.
insert into public.project_state (id, data)
  values ('feijoada-bloco', '{}'::jsonb)
  on conflict (id) do nothing;

insert into public.project_state (id, data)
  values ('bateria-piquinzada', '{}'::jsonb)
  on conflict (id) do nothing;

-- 1º Ensaio Aberto da Bateria Piquinzada — 27/12/2026, Feira do Piquim (Vespasiano/MG). Já vem
-- com o orçamento real da "PLANILHA ORÇAMENTÁRIA" anexada (20 itens de Custos), lançados TAMBÉM em
-- Entradas PMO > Custo por categoria (aparecem nos 3 cenários), e os parceiros de permuta
-- identificados nela (PMV, Grupo Tôqtô, Neide, Base, Fortis, Ana e Lázaro — cada um já vinculado
-- ao(s) item(ns) de Custos que cobre, usando o mesmo mecanismo de permuta de Patrocínios; o valor
-- coberto acompanha o Valor contratado do item automaticamente até alguém editar na mão).
-- Só os 3 itens SEM parceiro nomeado na planilha (Caixas, Operacional bar, Outros) contam como
-- custo real em dinheiro no Dashboard — os outros R$19.960 são cobertos por permuta/parceria: o
-- motor abate isso do Custo total do cenário (computeCustoGroups), então eles aparecem normalmente
-- em Custo por categoria sem distorcer Resultado/Margem/Break-even (permuta não é caixa).
-- Receita: só os 2 modelos de ingresso (R$10+1kg de alimento / R$20) — ainda sem nenhuma bebida
-- cadastrada (o PDF enviado não trouxe lista de bebidas/preços; adicione cada uma em Custos, com
-- Qtd. comprada + Preço de venda unitário, que aparecem sozinhas em Vendas > Itens vendidos).
-- Ajuste depois: capacidade (capMax) e % de conversão são só estimativas de partida (evento ao ar
-- livre, sem lotação fechada definida), e a mistura 50/50 entre os 2 ingressos também é um chute
-- inicial — corrija tudo em Entradas PMO conforme a expectativa real de público.
insert into public.project_state (id, data)
  values ('ensaio-aberto', '{"entradas":{"conservador":{"capMax":1500,"conversaoPct":0.7,"cortesias":0,"taxaPlataforma":0.07,"taxaCartao":0,"tributosIngressos":0,"consumoBruto":0,"custoOpConsumoPct":0,"bebidas":[],"outrasReceitas":0,"atracoes":{"cachePrincipal":0,"cacheApoio":0,"djs":0,"bandaAbertura":0,"participacoesEspeciais":0,"toqto":3000,"regiao1":300,"regiao2":300,"regiao3":300},"estrutura":{"palco":0,"som":0,"iluminacao":0,"led":0,"gerador":0,"banheiros":0,"gradil":0,"tendas":0,"mobiliario":0,"camarote":0,"decoracao":0,"somLuz":7800,"gridIluminacao":3000,"gradesBaixas":1050},"operacao":{"seguranca":{"qty":1,"unitCost":0},"brigadistas":{"qty":1,"unitCost":0},"bombeiro":{"qty":1,"unitCost":0},"ambulancia":{"qty":1,"unitCost":0},"limpeza":{"qty":1,"unitCost":0},"recepcao":{"qty":1,"unitCost":0},"producao":{"qty":1,"unitCost":0},"equipeApoio":{"qty":1,"unitCost":0},"licencas":{"qty":1,"unitCost":0},"ecad":{"qty":1,"unitCost":0},"seguroEvento":{"qty":1,"unitCost":0},"vigia":{"qty":1,"unitCost":200},"limpezaEA":{"qty":1,"unitCost":1000},"brigadista":{"qty":1,"unitCost":250},"segurancaEA":{"qty":1,"unitCost":1500},"caixasEA":{"qty":1,"unitCost":300},"operacionalBarEA":{"qty":1,"unitCost":300},"outrosEA":{"qty":1,"unitCost":1500}},"marketing":{"trafegoPago":0,"influenciadores":0,"designer":0,"fotografia":0,"filmagem":0,"assessoria":0,"midia":0,"impressos":0,"comunicacaoVisual":0,"publicidade":0,"videoMaker":0},"logistica":{"transporte":0,"passagens":0,"hospedagem":0,"alimentacao":0,"camarim":0,"transfers":0,"lancheOperacional":560,"camarimToqto":300,"camarimParticipacoes":100,"camarimBandaHarmonia":300},"outros":{"tributosReceita":0,"taxasBancarias":0,"comissoes":0,"despesasAdm":0,"contingenciaPct":0.07,"openBarValor":0}},"base":{"capMax":1500,"conversaoPct":0.7,"cortesias":0,"taxaPlataforma":0.07,"taxaCartao":0,"tributosIngressos":0,"consumoBruto":0,"custoOpConsumoPct":0,"bebidas":[],"outrasReceitas":0,"atracoes":{"cachePrincipal":0,"cacheApoio":0,"djs":0,"bandaAbertura":0,"participacoesEspeciais":0,"toqto":3000,"regiao1":300,"regiao2":300,"regiao3":300},"estrutura":{"palco":0,"som":0,"iluminacao":0,"led":0,"gerador":0,"banheiros":0,"gradil":0,"tendas":0,"mobiliario":0,"camarote":0,"decoracao":0,"somLuz":7800,"gridIluminacao":3000,"gradesBaixas":1050},"operacao":{"seguranca":{"qty":1,"unitCost":0},"brigadistas":{"qty":1,"unitCost":0},"bombeiro":{"qty":1,"unitCost":0},"ambulancia":{"qty":1,"unitCost":0},"limpeza":{"qty":1,"unitCost":0},"recepcao":{"qty":1,"unitCost":0},"producao":{"qty":1,"unitCost":0},"equipeApoio":{"qty":1,"unitCost":0},"licencas":{"qty":1,"unitCost":0},"ecad":{"qty":1,"unitCost":0},"seguroEvento":{"qty":1,"unitCost":0},"vigia":{"qty":1,"unitCost":200},"limpezaEA":{"qty":1,"unitCost":1000},"brigadista":{"qty":1,"unitCost":250},"segurancaEA":{"qty":1,"unitCost":1500},"caixasEA":{"qty":1,"unitCost":300},"operacionalBarEA":{"qty":1,"unitCost":300},"outrosEA":{"qty":1,"unitCost":1500}},"marketing":{"trafegoPago":0,"influenciadores":0,"designer":0,"fotografia":0,"filmagem":0,"assessoria":0,"midia":0,"impressos":0,"comunicacaoVisual":0,"publicidade":0,"videoMaker":0},"logistica":{"transporte":0,"passagens":0,"hospedagem":0,"alimentacao":0,"camarim":0,"transfers":0,"lancheOperacional":560,"camarimToqto":300,"camarimParticipacoes":100,"camarimBandaHarmonia":300},"outros":{"tributosReceita":0,"taxasBancarias":0,"comissoes":0,"despesasAdm":0,"contingenciaPct":0.08,"openBarValor":0}},"agressivo":{"capMax":1500,"conversaoPct":0.7,"cortesias":0,"taxaPlataforma":0.07,"taxaCartao":0,"tributosIngressos":0,"consumoBruto":0,"custoOpConsumoPct":0,"bebidas":[],"outrasReceitas":0,"atracoes":{"cachePrincipal":0,"cacheApoio":0,"djs":0,"bandaAbertura":0,"participacoesEspeciais":0,"toqto":3000,"regiao1":300,"regiao2":300,"regiao3":300},"estrutura":{"palco":0,"som":0,"iluminacao":0,"led":0,"gerador":0,"banheiros":0,"gradil":0,"tendas":0,"mobiliario":0,"camarote":0,"decoracao":0,"somLuz":7800,"gridIluminacao":3000,"gradesBaixas":1050},"operacao":{"seguranca":{"qty":1,"unitCost":0},"brigadistas":{"qty":1,"unitCost":0},"bombeiro":{"qty":1,"unitCost":0},"ambulancia":{"qty":1,"unitCost":0},"limpeza":{"qty":1,"unitCost":0},"recepcao":{"qty":1,"unitCost":0},"producao":{"qty":1,"unitCost":0},"equipeApoio":{"qty":1,"unitCost":0},"licencas":{"qty":1,"unitCost":0},"ecad":{"qty":1,"unitCost":0},"seguroEvento":{"qty":1,"unitCost":0},"vigia":{"qty":1,"unitCost":200},"limpezaEA":{"qty":1,"unitCost":1000},"brigadista":{"qty":1,"unitCost":250},"segurancaEA":{"qty":1,"unitCost":1500},"caixasEA":{"qty":1,"unitCost":300},"operacionalBarEA":{"qty":1,"unitCost":300},"outrosEA":{"qty":1,"unitCost":1500}},"marketing":{"trafegoPago":0,"influenciadores":0,"designer":0,"fotografia":0,"filmagem":0,"assessoria":0,"midia":0,"impressos":0,"comunicacaoVisual":0,"publicidade":0,"videoMaker":0},"logistica":{"transporte":0,"passagens":0,"hospedagem":0,"alimentacao":0,"camarim":0,"transfers":0,"lancheOperacional":560,"camarimToqto":300,"camarimParticipacoes":100,"camarimBandaHarmonia":300},"outros":{"tributosReceita":0,"taxasBancarias":0,"comissoes":0,"despesasAdm":0,"contingenciaPct":0.1,"openBarValor":0}}},"vendas":{"conservador":[{"id":"k973li3","lote":"Ingresso + 1kg de alimento","preco":10,"pctMix":0.5},{"id":"owsdmuc","lote":"Ingresso sem alimento","preco":20,"pctMix":0.5}],"base":[{"id":"l6c8qvm","lote":"Ingresso + 1kg de alimento","preco":10,"pctMix":0.5},{"id":"vvr2myr","lote":"Ingresso sem alimento","preco":20,"pctMix":0.5}],"agressivo":[{"id":"zghpcs4","lote":"Ingresso + 1kg de alimento","preco":10,"pctMix":0.5},{"id":"akj1jef","lote":"Ingresso sem alimento","preco":20,"pctMix":0.5}]},"patrocinios":{"conservador":[],"base":[{"id":"e45xn16","cota":"Apoio / Permuta","valorUnit":0,"qtd":9,"prob":1,"estagio":"Contratado","contrapartida":"Cobertura do custo correspondente (ver Custos)","perfil":"Parceiros do 1º Ensaio Aberto","fechamentos":[{"id":"o2tth2f","empresa":"PMV","parcelas":[],"comprovantes":[],"permuta":{"ativo":true,"coberturas":[{"custoId":"jsjwebi","valor":null},{"custoId":"ufa768r","valor":null},{"custoId":"j32vlkt","valor":null}]}},{"id":"1k4wyha","empresa":"Grupo Tôqtô (parceria)","parcelas":[],"comprovantes":[],"permuta":{"ativo":true,"coberturas":[{"custoId":"tymnu5u","valor":null}]}},{"id":"gwuzjrm","empresa":"Alguém da região 1 (participação)","parcelas":[],"comprovantes":[],"permuta":{"ativo":true,"coberturas":[{"custoId":"wzi5jdj","valor":null}]}},{"id":"x0zyv6d","empresa":"Alguém da região 2 (participação)","parcelas":[],"comprovantes":[],"permuta":{"ativo":true,"coberturas":[{"custoId":"yfdhftm","valor":null}]}},{"id":"dff3c7h","empresa":"Alguém da região 3 (participação)","parcelas":[],"comprovantes":[],"permuta":{"ativo":true,"coberturas":[{"custoId":"ikq54sv","valor":null}]}},{"id":"uj80o40","empresa":"Neide","parcelas":[],"comprovantes":[],"permuta":{"ativo":true,"coberturas":[{"custoId":"37isjwf","valor":null},{"custoId":"xfyqg3b","valor":null},{"custoId":"idnjfky","valor":null},{"custoId":"paz5q7t","valor":null}]}},{"id":"x2ppw7v","empresa":"Base (segurança/brigadista)","parcelas":[],"comprovantes":[],"permuta":{"ativo":true,"coberturas":[{"custoId":"kci473s","valor":null},{"custoId":"rspufup","valor":null},{"custoId":"w8cb4yx","valor":null}]}},{"id":"lduet1e","empresa":"Fortis (limpeza)","parcelas":[],"comprovantes":[],"permuta":{"ativo":true,"coberturas":[{"custoId":"7xeyd9a","valor":null}]}},{"id":"n52nebn","empresa":"Ana e Lázaro (publicidade)","parcelas":[],"comprovantes":[],"permuta":{"ativo":true,"coberturas":[{"custoId":"wwle03d","valor":null}]}}]}],"agressivo":[]},"itemCatalog":{"atracoes":[{"key":"toqto","label":"Grupo Tôqtô (cachê)"},{"key":"regiao1","label":"Alguém da região 1 (participação)"},{"key":"regiao2","label":"Alguém da região 2 (participação)"},{"key":"regiao3","label":"Alguém da região 3 (participação)"}],"estrutura":[{"key":"somLuz","label":"Sistema de som e luz"},{"key":"gridIluminacao","label":"Grid de iluminação 5x3m (2 linhas + orelhas P.A — Box Truss)"},{"key":"gradesBaixas","label":"Grades baixas com capa (30 unid.)"}],"operacao":[{"key":"vigia","label":"Vigia"},{"key":"limpezaEA","label":"Limpeza (4 un.)"},{"key":"brigadista","label":"Brigadista"},{"key":"segurancaEA","label":"Segurança (6 un.)"},{"key":"caixasEA","label":"Caixas (2 un.)"},{"key":"operacionalBarEA","label":"Operacional bar (3 un.)"},{"key":"outrosEA","label":"Outros / contingência operacional"}],"marketing":[{"key":"publicidade","label":"Publicidade (gráfica/institucional/sonora)"},{"key":"videoMaker","label":"Vídeo maker / foto (cobertura)"}],"logistica":[{"key":"lancheOperacional","label":"Lanche operacional (20 un.)"},{"key":"camarimToqto","label":"Camarim Tôqtô"},{"key":"camarimParticipacoes","label":"Camarim participações"},{"key":"camarimBandaHarmonia","label":"Camarim Banda Harmonia"}]},"costGroups":[{"key":"atracoes","label":"Atrações"},{"key":"estrutura","label":"Estrutura"},{"key":"operacao","label":"Operação"},{"key":"marketing","label":"Marketing"},{"key":"logistica","label":"Logística"}],"stageProb":{"Contratado":1,"Proposta Enviada":0.5,"Negociação":0.3,"Prospecção":0.15},"custos":[{"id":"tymnu5u","grupo":"Atrações","path":["atracoes","toqto"],"subcategoria":"Grupo Tôqtô (cachê)","computed":false,"fornecedor":"","descricao":"","orcamentoAprovado":null,"valorContratado":3000,"valorPago":0,"dataPrevista":"","dataPagamento":"","status":"Não iniciado","comprovantes":[],"responsavel":"Produção","obs":"","origemPagamento":"dominio"},{"id":"wzi5jdj","grupo":"Atrações","path":["atracoes","regiao1"],"subcategoria":"Alguém da região 1 (participação)","computed":false,"fornecedor":"","descricao":"","orcamentoAprovado":null,"valorContratado":300,"valorPago":0,"dataPrevista":"","dataPagamento":"","status":"Não iniciado","comprovantes":[],"responsavel":"Produção","obs":"","origemPagamento":"dominio"},{"id":"yfdhftm","grupo":"Atrações","path":["atracoes","regiao2"],"subcategoria":"Alguém da região 2 (participação)","computed":false,"fornecedor":"","descricao":"","orcamentoAprovado":null,"valorContratado":300,"valorPago":0,"dataPrevista":"","dataPagamento":"","status":"Não iniciado","comprovantes":[],"responsavel":"Produção","obs":"","origemPagamento":"dominio"},{"id":"ikq54sv","grupo":"Atrações","path":["atracoes","regiao3"],"subcategoria":"Alguém da região 3 (participação)","computed":false,"fornecedor":"","descricao":"","orcamentoAprovado":null,"valorContratado":300,"valorPago":0,"dataPrevista":"","dataPagamento":"","status":"Não iniciado","comprovantes":[],"responsavel":"Produção","obs":"","origemPagamento":"dominio"},{"id":"jsjwebi","grupo":"Estrutura","path":["estrutura","somLuz"],"subcategoria":"Sistema de som e luz","computed":false,"fornecedor":"","descricao":"","orcamentoAprovado":null,"valorContratado":7800,"valorPago":0,"dataPrevista":"","dataPagamento":"","status":"Não iniciado","comprovantes":[],"responsavel":"Produção","obs":"","origemPagamento":"dominio"},{"id":"ufa768r","grupo":"Estrutura","path":["estrutura","gridIluminacao"],"subcategoria":"Grid de iluminação 5x3m (2 linhas + orelhas P.A — Box Truss)","computed":false,"fornecedor":"","descricao":"","orcamentoAprovado":null,"valorContratado":3000,"valorPago":0,"dataPrevista":"","dataPagamento":"","status":"Não iniciado","comprovantes":[],"responsavel":"Produção","obs":"","origemPagamento":"dominio"},{"id":"j32vlkt","grupo":"Estrutura","path":["estrutura","gradesBaixas"],"subcategoria":"Grades baixas com capa (30 unid.)","computed":false,"fornecedor":"","descricao":"","orcamentoAprovado":null,"valorContratado":1050,"valorPago":0,"dataPrevista":"","dataPagamento":"","status":"Não iniciado","comprovantes":[],"responsavel":"Produção","obs":"","origemPagamento":"dominio"},{"id":"wwle03d","grupo":"Marketing","path":["marketing","publicidade"],"subcategoria":"Publicidade (gráfica/institucional/sonora)","computed":false,"fornecedor":"","descricao":"","orcamentoAprovado":null,"valorContratado":0,"valorPago":0,"dataPrevista":"","dataPagamento":"","status":"Não iniciado","comprovantes":[],"responsavel":"Marketing","obs":"","origemPagamento":"dominio"},{"id":"rassivt","grupo":"Marketing","path":["marketing","videoMaker"],"subcategoria":"Vídeo maker / foto (cobertura)","computed":false,"fornecedor":"","descricao":"","orcamentoAprovado":null,"valorContratado":0,"valorPago":0,"dataPrevista":"","dataPagamento":"","status":"Não iniciado","comprovantes":[],"responsavel":"Marketing","obs":"","origemPagamento":"dominio"},{"id":"37isjwf","grupo":"Logística","path":["logistica","lancheOperacional"],"subcategoria":"Lanche operacional (20 un.)","computed":false,"fornecedor":"","descricao":"","orcamentoAprovado":null,"valorContratado":560,"valorPago":0,"dataPrevista":"","dataPagamento":"","status":"Não iniciado","comprovantes":[],"responsavel":"Produção","obs":"","origemPagamento":"dominio"},{"id":"xfyqg3b","grupo":"Logística","path":["logistica","camarimToqto"],"subcategoria":"Camarim Tôqtô","computed":false,"fornecedor":"","descricao":"","orcamentoAprovado":null,"valorContratado":300,"valorPago":0,"dataPrevista":"","dataPagamento":"","status":"Não iniciado","comprovantes":[],"responsavel":"Produção","obs":"","origemPagamento":"dominio"},{"id":"idnjfky","grupo":"Logística","path":["logistica","camarimParticipacoes"],"subcategoria":"Camarim participações","computed":false,"fornecedor":"","descricao":"","orcamentoAprovado":null,"valorContratado":100,"valorPago":0,"dataPrevista":"","dataPagamento":"","status":"Não iniciado","comprovantes":[],"responsavel":"Produção","obs":"","origemPagamento":"dominio"},{"id":"paz5q7t","grupo":"Logística","path":["logistica","camarimBandaHarmonia"],"subcategoria":"Camarim Banda Harmonia","computed":false,"fornecedor":"","descricao":"","orcamentoAprovado":null,"valorContratado":300,"valorPago":0,"dataPrevista":"","dataPagamento":"","status":"Não iniciado","comprovantes":[],"responsavel":"Produção","obs":"","origemPagamento":"dominio"},{"id":"kci473s","grupo":"Operação","path":["operacao","vigia"],"subcategoria":"Vigia","computed":false,"fornecedor":"","descricao":"","orcamentoAprovado":null,"valorContratado":200,"valorPago":0,"dataPrevista":"","dataPagamento":"","status":"Não iniciado","comprovantes":[],"responsavel":"Produção","obs":"","origemPagamento":"dominio"},{"id":"7xeyd9a","grupo":"Operação","path":["operacao","limpezaEA"],"subcategoria":"Limpeza (4 un.)","computed":false,"fornecedor":"","descricao":"","orcamentoAprovado":null,"valorContratado":1000,"valorPago":0,"dataPrevista":"","dataPagamento":"","status":"Não iniciado","comprovantes":[],"responsavel":"Produção","obs":"","origemPagamento":"dominio"},{"id":"rspufup","grupo":"Operação","path":["operacao","brigadista"],"subcategoria":"Brigadista","computed":false,"fornecedor":"","descricao":"","orcamentoAprovado":null,"valorContratado":250,"valorPago":0,"dataPrevista":"","dataPagamento":"","status":"Não iniciado","comprovantes":[],"responsavel":"Produção","obs":"","origemPagamento":"dominio"},{"id":"w8cb4yx","grupo":"Operação","path":["operacao","segurancaEA"],"subcategoria":"Segurança (6 un.)","computed":false,"fornecedor":"","descricao":"","orcamentoAprovado":null,"valorContratado":1500,"valorPago":0,"dataPrevista":"","dataPagamento":"","status":"Não iniciado","comprovantes":[],"responsavel":"Produção","obs":"","origemPagamento":"dominio"},{"id":"oq7hoim","grupo":"Operação","path":["operacao","caixasEA"],"subcategoria":"Caixas (2 un.)","computed":false,"fornecedor":"","descricao":"","orcamentoAprovado":null,"valorContratado":300,"valorPago":0,"dataPrevista":"","dataPagamento":"","status":"Não iniciado","comprovantes":[],"responsavel":"Produção","obs":"","origemPagamento":"dominio"},{"id":"meffrzr","grupo":"Operação","path":["operacao","operacionalBarEA"],"subcategoria":"Operacional bar (3 un.)","computed":false,"fornecedor":"","descricao":"","orcamentoAprovado":null,"valorContratado":300,"valorPago":0,"dataPrevista":"","dataPagamento":"","status":"Não iniciado","comprovantes":[],"responsavel":"Produção","obs":"","origemPagamento":"dominio"},{"id":"zu46mrb","grupo":"Operação","path":["operacao","outrosEA"],"subcategoria":"Outros / contingência operacional","computed":false,"fornecedor":"","descricao":"","orcamentoAprovado":null,"valorContratado":1500,"valorPago":0,"dataPrevista":"","dataPagamento":"","status":"Não iniciado","comprovantes":[],"responsavel":"Produção","obs":"","origemPagamento":"dominio"}],"riscos":[{"id":"wjgg8op","categoria":"Financeiro","risco":"Déficit de caixa antes do evento","causa":"Concentração de custos (sinais/cachês) no início do cronograma","consequencia":"Necessidade de aporte emergencial ou atraso de pagamentos","prob":3,"impacto":4,"resposta":"Mitigar","plano":"Negociar prazos de pagamento e escalonar sinais; manter linha de crédito de contingência","responsavel":"Produção","prazo":"","status":"Aberto"},{"id":"4noqry5","categoria":"Financeiro","risco":"Estouro do orçamento aprovado (BAC)","causa":"Reestimativas subdimensionadas em itens de estrutura/produção","consequencia":"Redução da margem ou necessidade de patrocínio extra","prob":3,"impacto":3,"resposta":"Mitigar","plano":"Acompanhar EAC semanalmente na aba Custos; travar reserva de contingência","responsavel":"Produção","prazo":"","status":"Aberto"},{"id":"izvh56j","categoria":"Comercial","risco":"Baixa velocidade de vendas de ingressos","causa":"Concorrência de eventos na mesma data/região","consequencia":"Meta de pagantes não atingida, pressão sobre break-even","prob":3,"impacto":4,"resposta":"Mitigar","plano":"Reforçar campanha de tráfego pago e ação de lotes promocionais","responsavel":"Produção","prazo":"","status":"Aberto"},{"id":"390jgiw","categoria":"Ingressos","risco":"Excesso de cortesias/permutas","causa":"Falta de política formal de cortesias","consequencia":"Redução da receita líquida de bilheteria","prob":2,"impacto":3,"resposta":"Mitigar","plano":"Definir e aprovar limite máximo de cortesias por área","responsavel":"Produção","prazo":"","status":"Aberto"},{"id":"3901ou9","categoria":"Patrocínio","risco":"Não fechamento das cotas em negociação","causa":"Ciclo de decisão do patrocinador mais longo que o cronograma do evento","consequencia":"Cobertura do cachê principal comprometida","prob":4,"impacto":5,"resposta":"Mitigar","plano":"Priorizar pipeline com follow-up semanal; ter plano B de cotas menores","responsavel":"Produção","prazo":"","status":"Aberto"},{"id":"3sq9omx","categoria":"Patrocínio","risco":"Inadimplência de patrocinador contratado","causa":"Fragilidade financeira do patrocinador","consequencia":"Receita esperada não realizada","prob":2,"impacto":4,"resposta":"Transferir","plano":"Formalizar contrato com sinal e garantias; nota fiscal antecipada","responsavel":"Produção","prazo":"","status":"Aberto"},{"id":"ulcydyr","categoria":"Artista","risco":"Cancelamento da atração principal","causa":"Agenda do artista, motivos de saúde ou força maior","consequencia":"Reformulação total do line-up e possível cancelamento do evento","prob":2,"impacto":5,"resposta":"Mitigar","plano":"Cláusula contratual de contingência e seguro de cancelamento","responsavel":"Produção","prazo":"","status":"Aberto"},{"id":"w056sg5","categoria":"Artista","risco":"Aumento do cachê em renegociação","causa":"Alta demanda de mercado pela atração","consequencia":"Piora do break-even e da margem","prob":2,"impacto":3,"resposta":"Aceitar","plano":"Fechar contrato com valor travado o quanto antes (ver Gate 2)","responsavel":"Produção","prazo":"","status":"Aberto"},{"id":"j7ykj0r","categoria":"Fornecedor","risco":"Fornecedor-chave (estrutura/som) não entrega","causa":"Concentração em fornecedor único, sem plano B","consequencia":"Impacto direto na qualidade e segurança do evento","prob":2,"impacto":4,"resposta":"Mitigar","plano":"Contratar fornecedor backup e prever multas contratuais","responsavel":"Produção","prazo":"","status":"Aberto"},{"id":"8thdsck","categoria":"Infraestrutura","risco":"Falha estrutural (palco/gradil/energia)","causa":"Montagem fora do padrão técnico ou fiscalização insuficiente","consequencia":"Risco à segurança do público e possível interdição","prob":2,"impacto":5,"resposta":"Mitigar","plano":"Laudo técnico (ART) obrigatório e vistoria antes da abertura dos portões","responsavel":"Produção","prazo":"","status":"Aberto"},{"id":"dildnpu","categoria":"Segurança","risco":"Incidente de segurança/tumulto","causa":"Efetivo de segurança subdimensionado para o público","consequencia":"Risco à integridade física e exposição jurídica/reputacional","prob":2,"impacto":5,"resposta":"Mitigar","plano":"Dimensionar segurança conforme normas e plano de emergência","responsavel":"Produção","prazo":"","status":"Aberto"},{"id":"t9qzzq1","categoria":"Licenciamento","risco":"Atraso ou negativa de alvará/licença","causa":"Documentação incompleta ou prazo apertado junto ao órgão público","consequencia":"Risco de cancelamento ou adiamento do evento","prob":2,"impacto":5,"resposta":"Mitigar","plano":"Iniciar processo de licenciamento com folga mínima de 90 dias","responsavel":"Produção","prazo":"","status":"Aberto"},{"id":"hgfa96y","categoria":"Clima","risco":"Condições climáticas adversas no dia do evento","causa":"Evento ao ar livre em período de chuvas","consequencia":"Queda de público, custos extras de cobertura, risco de segurança","prob":3,"impacto":3,"resposta":"Transferir","plano":"Contratar seguro climático e plano de contingência de cobertura","responsavel":"Produção","prazo":"","status":"Aberto"},{"id":"5qohhxh","categoria":"Marketing","risco":"Baixo engajamento das campanhas digitais","causa":"Criativos/mensagens não performando como esperado","consequencia":"Reforça o risco comercial de baixa venda de ingressos","prob":3,"impacto":3,"resposta":"Mitigar","plano":"Testes A/B de criativos e realocação ágil de verba de mídia","responsavel":"Produção","prazo":"","status":"Aberto"},{"id":"5comaac","categoria":"Operação","risco":"Falha na operação de credenciamento/portaria","causa":"Equipe insuficiente ou sistema de check-in instável","consequencia":"Filas, atraso na abertura, insatisfação do público","prob":3,"impacto":2,"resposta":"Mitigar","plano":"Testar sistema de credenciamento antes do evento e reforçar equipe","responsavel":"Produção","prazo":"","status":"Aberto"},{"id":"1t3449i","categoria":"Operação","risco":"Acidente de trabalho na montagem/desmontagem","causa":"Prazos apertados e equipe terceirizada sem treinamento","consequencia":"Risco jurídico, atraso no cronograma físico","prob":2,"impacto":4,"resposta":"Mitigar","plano":"Exigir NRs e treinamento de segurança de todos os fornecedores","responsavel":"Produção","prazo":"","status":"Aberto"}],"gates":{"pctPatrocinioMin":0.6,"pctVendasMin":0.7,"gate3":"Não","resp":{"g1":"Diretoria","g2":"Comercial","g3":"Produção","g4":"Operações","g5":"Direção Geral"},"prazo":{"g1":"","g2":"","g3":"","g4":"","g5":""},"decisao":{"g1":"Pendente","g2":"Pendente","g3":"Pendente","g4":"Pendente","g5":"Pendente"}},"venda":{"dataInicio":"2026-12-02","dataEvento":"2026-12-27","vendidosHoje":0,"valorRecebido":0},"contribuintesBateria":[],"fluxo":{"saldoInicial":0,"scen":"base","pctEnt":{"receitaIngressos":[0,0.05,0.1,0.1,0.1,0.05,0.05,0.05,0.1,0.15,0.15,0.1,0,0,0],"patrocinio":[0.05,0.1,0.15,0.15,0.1,0.05,0.05,0.05,0.1,0.1,0.05,0.05,0,0,0],"receitaConsumo":[0,0,0,0,0,0,0,0,0,0,0,1,0,0,0],"itensVendidos":[0,0,0,0,0,0,0,0,0,0,0,0,0,0,0],"outras":[0,0,0,0,0,0,0,0,0,0,0.5,0.5,0,0,0],"contribuicoesBateria":[0.05,0.05,0.05,0.05,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0,0,0],"receitaMesas":[0,0,0,0,0,0,0,0,0,0,0,0,0,0,0]},"pctSai":{"subAtracoes":[0,0.2,0,0,0,0,0,0,0,0,0.3,0.5,0,0,0],"subEstrutura":[0,0,0,0,0,0,0,0,0.1,0.2,0.3,0.4,0,0,0],"subOperacao":[0,0,0,0,0,0,0,0,0.05,0.15,0.3,0.5,0,0,0],"subMarketing":[0.05,0.05,0.05,0.05,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0,0,0],"subLogistica":[0,0,0,0,0,0,0,0,0.1,0.2,0.3,0.4,0,0,0],"subExtra":[0.05,0.05,0.05,0.05,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0.1,0,0,0],"despesasAdm":[0.08,0.08,0.08,0.08,0.09,0.09,0.09,0.09,0.09,0.08,0.08,0.07,0,0,0],"custoTaxaIngressos":[0,0.05,0.1,0.1,0.1,0.05,0.05,0.05,0.1,0.15,0.15,0.1,0,0,0],"openBar":[0,0,0,0,0,0,0,0,0,0,0.3,0.7,0,0,0],"contingenciaValor":[0,0,0,0,0,0,0,0,0,0.2,0.3,0.5,0,0,0],"restituicoesAprovadas":[0.09,0.09,0.09,0.09,0.08,0.08,0.08,0.08,0.08,0.08,0.08,0.08,0,0,0]}},"params":{"margemVerde":0.1,"msegVerde":0.15,"margemVermelho":0},"breakeven":{"scen":"base","simPatrocinio":100000,"simIngressos":2500,"simCache":220000,"simMargem":0.1},"sensibilidade":{"scen":"base"},"score":{"weights":{"margem":0.25,"mseg":0.2,"patro":0.15,"exposicao":0.1,"contratado":0.1,"contingencia":0.05,"riscos":0.1,"capgiro":0.05},"metas":{"margem":0.2,"mseg":0.25},"bands":[[80,100,"VIÁVEL / GO"],[65,79.999,"VIÁVEL COM ATENÇÃO"],[50,64.999,"ALTO RISCO / REAVALIAR"],[0,49.999,"NÃO RECOMENDADO / NO-GO"]],"scen":"base"},"ui":{"scenTab":{"entradas":"base","vendas":"base","patrocinios":"base","breakeven":"base","sensibilidade":"base"},"entradasSection":"evento"}}'::jsonb)
  on conflict (id) do nothing;

-- ============================================================
-- 7) RESTITUIÇÃO DE CAIXA (compras do próprio bolso, com comprovante)
-- ============================================================
-- Qualquer usuário aprovado (admin OU convidado) pode lançar uma compra que fez do
-- próprio bolso e anexar o comprovante. Todo mundo aprovado pode VER os lançamentos
-- (transparência), mas só administrador aprova/rejeita — sempre pela função
-- admin_review_reimbursement() abaixo, nunca por UPDATE direto do cliente.
create table if not exists public.reimbursements (
  id uuid primary key default gen_random_uuid(),
  project_id text not null references public.project_state(id),
  user_id uuid not null references auth.users(id),
  user_email text not null,
  descricao text not null,
  valor numeric not null check (valor > 0),
  data_compra date,
  comprovante_path text,
  status text not null default 'pendente' check (status in ('pendente','aprovado','rejeitado')),
  obs_admin text,
  created_at timestamptz not null default now(),
  reviewed_by uuid references auth.users(id),
  reviewed_at timestamptz
);

alter table public.reimbursements enable row level security;

drop policy if exists "reimb_select_approved" on public.reimbursements;
create policy "reimb_select_approved" on public.reimbursements
  for select using (
    exists (select 1 from public.profiles p where p.id = auth.uid() and p.status = 'approved')
  );

-- qualquer aprovado cria SEU PRÓPRIO lançamento, sempre começando como 'pendente'
-- (o valor de status que o cliente mandar é ignorado por causa do "with check" abaixo)
drop policy if exists "reimb_insert_approved" on public.reimbursements;
create policy "reimb_insert_approved" on public.reimbursements
  for insert with check (
    user_id = auth.uid() and status = 'pendente'
    and exists (select 1 from public.profiles p where p.id = auth.uid() and p.status = 'approved')
  );

-- o próprio autor pode excluir enquanto está pendente (corrigir engano); admin pode excluir qualquer um
drop policy if exists "reimb_delete_owner_pending_or_admin" on public.reimbursements;
create policy "reimb_delete_owner_pending_or_admin" on public.reimbursements
  for delete using (
    (user_id = auth.uid() and status = 'pendente')
    or exists (select 1 from public.profiles p where p.id = auth.uid() and p.status = 'approved' and p.role = 'admin')
  );

-- sem policy de UPDATE — aprovar/rejeitar é sempre por esta função, que confere admin no servidor
create or replace function public.admin_review_reimbursement(
  target_id uuid,
  new_status text,
  admin_obs text default null
)
returns void
language plpgsql
security definer set search_path = public
as $$
begin
  if not exists (
    select 1 from public.profiles
    where id = auth.uid() and role = 'admin' and status = 'approved'
  ) then
    raise exception 'Apenas administradores aprovados podem revisar restituições.';
  end if;

  if new_status not in ('pendente','aprovado','rejeitado') then
    raise exception 'status inválido';
  end if;

  update public.reimbursements
    set status = new_status, obs_admin = admin_obs, reviewed_by = auth.uid(), reviewed_at = now()
    where id = target_id;
end;
$$;

-- bucket de armazenamento dos comprovantes (imagem ou PDF) — privado, só quem está
-- logado e aprovado no app consegue subir/ver arquivos dele
insert into storage.buckets (id, name, public)
  values ('comprovantes', 'comprovantes', false)
  on conflict (id) do nothing;

drop policy if exists "comprovantes_insert_approved" on storage.objects;
create policy "comprovantes_insert_approved" on storage.objects
  for insert with check (
    bucket_id = 'comprovantes'
    and exists (select 1 from public.profiles p where p.id = auth.uid() and p.status = 'approved')
  );

drop policy if exists "comprovantes_select_approved" on storage.objects;
create policy "comprovantes_select_approved" on storage.objects
  for select using (
    bucket_id = 'comprovantes'
    and exists (select 1 from public.profiles p where p.id = auth.uid() and p.status = 'approved')
  );

-- ============================================================
-- 8) ADMINISTRADOR POR PROJETO (admin só num domínio, convidado nos outros)
-- ============================================================
-- Por padrão o papel GLOBAL (profiles.role) vale em todos os projetos. Esta
-- tabela guarda EXCEÇÕES por projeto: se existir uma linha aqui pra
-- (projeto, usuário), ela manda SÓ NAQUELE projeto, por cima do papel global —
-- sem mudar o papel do usuário nos outros projetos.
create table if not exists public.project_roles (
  project_id text not null references public.project_state(id),
  user_id uuid not null references auth.users(id),
  role text not null check (role in ('admin','convidado')),
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id),
  primary key (project_id, user_id)
);

alter table public.project_roles enable row level security;

-- qualquer aprovado le (precisa pra calcular o proprio papel efetivo em cada projeto)
drop policy if exists "project_roles_select_approved" on public.project_roles;
create policy "project_roles_select_approved" on public.project_roles
  for select using (
    exists (select 1 from public.profiles p where p.id = auth.uid() and p.status = 'approved')
  );

-- sem policy de insert/update/delete direto — sempre pelas funcoes abaixo

-- papel EFETIVO de um usuario num projeto: exceção em project_roles manda; senão
-- vale o papel global (profiles.role). Usada pelas policies e pelo app (client).
create or replace function public.effective_role(target_project text, target_user uuid)
returns text
language sql
stable
security definer set search_path = public
as $$
  select coalesce(
    (select pr.role from public.project_roles pr where pr.project_id = target_project and pr.user_id = target_user),
    (select p.role from public.profiles p where p.id = target_user)
  );
$$;

-- so quem ja e admin (global OU so daquele projeto) pode criar/trocar uma excecao
create or replace function public.admin_set_project_role(
  target_project text,
  target_user uuid,
  new_role text
)
returns void
language plpgsql
security definer set search_path = public
as $$
begin
  if not exists (select 1 from public.profiles where id = auth.uid() and status = 'approved')
     or public.effective_role(target_project, auth.uid()) is distinct from 'admin' then
    raise exception 'Apenas administradores (globais ou deste projeto) podem alterar papéis.';
  end if;

  if new_role not in ('admin','convidado') then
    raise exception 'papel inválido';
  end if;

  insert into public.project_roles (project_id, user_id, role, updated_by)
    values (target_project, target_user, new_role, auth.uid())
  on conflict (project_id, user_id) do update
    set role = excluded.role, updated_at = now(), updated_by = excluded.updated_by;
end;
$$;

-- remove a excecao (o usuario volta a usar o papel global nesse projeto)
create or replace function public.admin_clear_project_role(
  target_project text,
  target_user uuid
)
returns void
language plpgsql
security definer set search_path = public
as $$
begin
  if not exists (select 1 from public.profiles where id = auth.uid() and status = 'approved')
     or public.effective_role(target_project, auth.uid()) is distinct from 'admin' then
    raise exception 'Apenas administradores (globais ou deste projeto) podem alterar papéis.';
  end if;

  delete from public.project_roles where project_id = target_project and user_id = target_user;
end;
$$;

-- a partir daqui, "e admin" pra gravar em project_state e revisar restituicoes
-- passa a considerar o papel POR PROJETO (com fallback pro papel global)

drop policy if exists "project_state_update_admin" on public.project_state;
create policy "project_state_update_admin" on public.project_state
  for update using (
    public.effective_role(id, auth.uid()) = 'admin'
  );

drop policy if exists "reimb_delete_owner_pending_or_admin" on public.reimbursements;
create policy "reimb_delete_owner_pending_or_admin" on public.reimbursements
  for delete using (
    (user_id = auth.uid() and status = 'pendente')
    or public.effective_role(project_id, auth.uid()) = 'admin'
  );

create or replace function public.admin_review_reimbursement(
  target_id uuid,
  new_status text,
  admin_obs text default null
)
returns void
language plpgsql
security definer set search_path = public
as $$
declare
  target_project text;
begin
  select project_id into target_project from public.reimbursements where id = target_id;

  if target_project is null or public.effective_role(target_project, auth.uid()) is distinct from 'admin' then
    raise exception 'Apenas administradores (globais ou deste projeto) podem revisar restituições.';
  end if;

  if new_status not in ('pendente','aprovado','rejeitado') then
    raise exception 'status inválido';
  end if;

  update public.reimbursements
    set status = new_status, obs_admin = admin_obs, reviewed_by = auth.uid(), reviewed_at = now()
    where id = target_id;
end;
$$;

-- ============================================================
-- 9) RESTITUIÇÃO DE CAIXA — status "pago" (dinheiro devolvido de verdade)
-- ============================================================
-- "Aprovado" só reconhece o gasto como legítimo (já entra no custo do evento). "Pago" é quando o
-- dinheiro de fato sai do caixa e volta pra pessoa — é ESSE status que deduz do saldo de caixa
-- compartilhado entre os domínios (seção 10). Guarda também o comprovante do PAGAMENTO em si
-- (ex.: print do PIX), separado do comprovante da COMPRA que a pessoa já anexou ao lançar.
alter table public.reimbursements
  add column if not exists pagamento_comprovante_path text,
  add column if not exists paid_by uuid references auth.users(id),
  add column if not exists paid_at timestamptz;

alter table public.reimbursements drop constraint if exists reimbursements_status_check;
alter table public.reimbursements add constraint reimbursements_status_check
  check (status in ('pendente','aprovado','rejeitado','pago'));

-- a versão antiga (3 parâmetros) precisa ser removida explicitamente — "create or replace"
-- NÃO substitui uma função com assinatura diferente, ele cria uma segunda função por cima.
-- Com as duas no banco, uma chamada com só 3 argumentos fica ambígua (o Postgres não sabe
-- se é a antiga ou a nova com o 4º parâmetro no padrão), e toda aprovação passa a falhar com
-- "Could not choose the best candidate function".
drop function if exists public.admin_review_reimbursement(uuid, text, text);

create or replace function public.admin_review_reimbursement(
  target_id uuid,
  new_status text,
  admin_obs text default null,
  pagamento_comprovante_path text default null
)
returns void
language plpgsql
security definer set search_path = public
as $$
declare
  target_project text;
begin
  select project_id into target_project from public.reimbursements where id = target_id;

  if target_project is null or public.effective_role(target_project, auth.uid()) is distinct from 'admin' then
    raise exception 'Apenas administradores (globais ou deste projeto) podem revisar restituições.';
  end if;

  if new_status not in ('pendente','aprovado','rejeitado','pago') then
    raise exception 'status inválido';
  end if;
  if new_status = 'pago' and pagamento_comprovante_path is null then
    raise exception 'Anexe o comprovante do pagamento antes de marcar como pago.';
  end if;

  update public.reimbursements r
    set status = new_status, obs_admin = admin_obs, reviewed_by = auth.uid(), reviewed_at = now(),
        pagamento_comprovante_path = coalesce(admin_review_reimbursement.pagamento_comprovante_path, r.pagamento_comprovante_path),
        paid_by = case when new_status='pago' then auth.uid() else r.paid_by end,
        paid_at = case when new_status='pago' then now() else r.paid_at end
    where r.id = target_id;
end;
$$;

-- ============================================================
-- 10) SALDO DE CAIXA COMPARTILHADO (um caixa físico só, entre TODOS os domínios)
-- ============================================================
-- Guarda só o saldo INICIAL (um número da organização inteira, não de 1 evento). O saldo atual é
-- calculado ao vivo pelo app (PmoFrame): saldo inicial + tudo que já foi RECEBIDO de venda de
-- ingressos (em qualquer domínio) − tudo que já foi PAGO em Custos (em qualquer domínio) − tudo
-- que já foi PAGO em restituições de caixa (em qualquer domínio). O mesmo número aparece em
-- todos os 3 domínios.
create table if not exists public.org_cash (
  id text primary key default 'main',
  saldo_inicial numeric not null default 0,
  updated_at timestamptz not null default now(),
  updated_by uuid references auth.users(id)
);

insert into public.org_cash (id) values ('main') on conflict (id) do nothing;

alter table public.org_cash enable row level security;

drop policy if exists "org_cash_select_approved" on public.org_cash;
create policy "org_cash_select_approved" on public.org_cash
  for select using (
    exists (select 1 from public.profiles p where p.id = auth.uid() and p.status = 'approved')
  );

-- só administrador GLOBAL altera o saldo inicial — é um número da organização inteira, não
-- de um projeto só, então não usa o papel por projeto (effective_role) aqui de propósito
drop policy if exists "org_cash_update_global_admin" on public.org_cash;
create policy "org_cash_update_global_admin" on public.org_cash
  for update using (
    exists (select 1 from public.profiles p where p.id = auth.uid() and p.status = 'approved' and p.role = 'admin')
  );

-- ============================================================
-- 11) RESERVA DE MESAS (Feijoada do Bloco) — qualquer aprovado reserva, não só admin
-- ============================================================
-- Diferente do resto do app (onde só admin grava em project_state — ver seção 8), aqui
-- QUALQUER usuário aprovado (admin ou convidado) pode reservar uma mesa livre pra si, e
-- pode reservar MAIS DE UMA (não tem limite de 1 reserva por pessoa). Por isso mesa vive
-- numa tabela própria, não dentro do project_state — assim o RLS consegue liberar a escrita
-- só da própria reserva, sem abrir escrita no resto dos dados financeiros do projeto.
-- Mesa "livre" = simplesmente não tem linha aqui pra aquele número; reservar = inserir uma
-- linha; a PRIMARY KEY (project_id, numero) garante que duas pessoas não conseguem reservar
-- a mesma mesa ao mesmo tempo (quem perder a corrida recebe erro de violação de unicidade).
create table if not exists public.mesa_reservas (
  project_id text not null references public.project_state(id),
  numero int not null check (numero between 1 and 100),
  user_id uuid not null references auth.users(id),
  user_email text not null,
  reservado_por text not null,
  telefone text not null default '',
  pessoas jsonb not null default '[]'::jsonb,
  obs text not null default '',
  status text not null default 'reservada' check (status in ('reservada','paga')),
  data_reserva date not null default current_date,
  data_pagamento date,
  valor_pago numeric not null default 0,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  primary key (project_id, numero)
);

-- quem fez o último lançamento de pagamento (status/data/valor) dessa mesa — qualquer usuário
-- aprovado pode registrar pagamento agora (não só admin, ver registrar_pagamento_mesa abaixo),
-- então isso aqui é o jeito de conferir depois quem confirmou cada mesa
alter table public.mesa_reservas
  add column if not exists lancado_por_user_id uuid references auth.users(id),
  add column if not exists lancado_por_email text;

alter table public.mesa_reservas enable row level security;

-- todo aprovado vê todas as reservas (mapa de mesas é público pra quem está logado)
drop policy if exists "mesa_reservas_select_approved" on public.mesa_reservas;
create policy "mesa_reservas_select_approved" on public.mesa_reservas
  for select using (
    exists (select 1 from public.profiles p where p.id = auth.uid() and p.status = 'approved')
  );

-- qualquer aprovado reserva uma mesa LIVRE pra si (sempre como pendente de pagamento —
-- confirmar "paga" é sempre função de admin, nunca o próprio cliente manda esse status)
drop policy if exists "mesa_reservas_insert_approved" on public.mesa_reservas;
create policy "mesa_reservas_insert_approved" on public.mesa_reservas
  for insert with check (
    user_id = auth.uid() and status = 'reservada' and valor_pago = 0 and data_pagamento is null
    and exists (select 1 from public.profiles p where p.id = auth.uid() and p.status = 'approved')
  );

-- o próprio autor cancela a reserva enquanto ainda não foi confirmada como paga; admin do
-- domínio cancela qualquer uma (ex.: liberar mesa de quem desistiu)
drop policy if exists "mesa_reservas_delete_owner_pending_or_admin" on public.mesa_reservas;
create policy "mesa_reservas_delete_owner_pending_or_admin" on public.mesa_reservas
  for delete using (
    (user_id = auth.uid() and status = 'reservada')
    or public.effective_role(project_id, auth.uid()) = 'admin'
  );

-- sem policy de UPDATE direto — editar os dados da própria reserva (o dono) ou confirmar
-- pagamento/trocar status/reatribuir (admin) é sempre por uma das funções abaixo

-- o próprio dono ajusta nome/telefone/acompanhantes/obs da reserva — NUNCA status nem
-- valor pago (isso é sempre confirmação de admin, assim como em todo o resto do app)
create or replace function public.update_my_mesa_reserva(
  p_project text,
  p_numero int,
  p_nome text,
  p_telefone text,
  p_pessoas jsonb,
  p_obs text
)
returns void
language plpgsql
security definer set search_path = public
as $$
begin
  if p_nome is null or length(trim(p_nome)) = 0 then
    raise exception 'Informe o nome de quem reservou.';
  end if;

  update public.mesa_reservas
    set reservado_por = p_nome, telefone = coalesce(p_telefone,''),
        pessoas = coalesce(p_pessoas, '[]'::jsonb), obs = coalesce(p_obs,''),
        updated_at = now()
    where project_id = p_project and numero = p_numero and user_id = auth.uid();

  if not found then
    raise exception 'Reserva não encontrada ou você não é o dono dela.';
  end if;
end;
$$;

-- só admin do domínio confirma pagamento, troca status ou reatribui/edita qualquer mesa
-- (inclusive criar a reserva direto por ela, sem depender de alguém ter se auto-reservado)
create or replace function public.admin_save_mesa_reserva(
  p_project text,
  p_numero int,
  p_nome text,
  p_telefone text,
  p_pessoas jsonb,
  p_obs text,
  p_status text,
  p_data_pagamento date,
  p_valor_pago numeric
)
returns void
language plpgsql
security definer set search_path = public
as $$
begin
  if public.effective_role(p_project, auth.uid()) is distinct from 'admin' then
    raise exception 'Apenas administradores deste domínio podem editar reservas de mesa.';
  end if;
  if p_status not in ('reservada','paga') then
    raise exception 'status inválido';
  end if;
  if p_nome is null or length(trim(p_nome)) = 0 then
    raise exception 'Informe o nome de quem reservou.';
  end if;

  insert into public.mesa_reservas
    (project_id, numero, user_id, user_email, reservado_por, telefone, pessoas, obs, status, data_pagamento, valor_pago, lancado_por_user_id, lancado_por_email)
  values (
    p_project, p_numero, auth.uid(), coalesce((select email from public.profiles where id = auth.uid()), ''),
    p_nome, coalesce(p_telefone,''), coalesce(p_pessoas,'[]'::jsonb), coalesce(p_obs,''),
    p_status, p_data_pagamento, coalesce(p_valor_pago,0),
    auth.uid(), coalesce((select email from public.profiles where id = auth.uid()), '')
  )
  on conflict (project_id, numero) do update
    set reservado_por = excluded.reservado_por, telefone = excluded.telefone,
        pessoas = excluded.pessoas, obs = excluded.obs, status = excluded.status,
        data_pagamento = excluded.data_pagamento, valor_pago = excluded.valor_pago,
        lancado_por_user_id = excluded.lancado_por_user_id, lancado_por_email = excluded.lancado_por_email,
        updated_at = now();
end;
$$;

-- qualquer usuário aprovado (não só admin) registra se uma mesa já foi paga ou não e o valor —
-- diferente do resto do formulário (nome/telefone/pessoas, que continua só do dono ou admin),
-- confirmar pagamento agora é liberado pra qualquer um que estiver ajudando a cobrar na festa.
-- Fica gravado quem fez esse lançamento (lancado_por_*) pra dar pra conferir depois. Só funciona
-- numa mesa que já tem reserva — não cria reserva nova nem mexe em nome/telefone/pessoas/obs.
create or replace function public.registrar_pagamento_mesa(
  p_project text,
  p_numero int,
  p_status text,
  p_data_pagamento date,
  p_valor_pago numeric
)
returns void
language plpgsql
security definer set search_path = public
as $$
begin
  if not exists (select 1 from public.profiles where id = auth.uid() and status = 'approved') then
    raise exception 'Apenas usuários aprovados podem registrar pagamento de mesa.';
  end if;
  if p_status not in ('reservada','paga') then
    raise exception 'status inválido';
  end if;

  update public.mesa_reservas
    set status = p_status, data_pagamento = p_data_pagamento, valor_pago = coalesce(p_valor_pago,0),
        lancado_por_user_id = auth.uid(),
        lancado_por_email = coalesce((select email from public.profiles where id = auth.uid()), ''),
        updated_at = now()
    where project_id = p_project and numero = p_numero;

  if not found then
    raise exception 'Essa mesa ainda não tem reserva — não é possível registrar pagamento.';
  end if;
end;
$$;

-- garante que mudanças em mesa_reservas chegam ao vivo pra todo mundo olhando o mapa ao
-- mesmo tempo (duas pessoas reservando mesas diferentes na mesma hora, por exemplo)
do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime')
     and not exists (
       select 1 from pg_publication_tables
       where pubname = 'supabase_realtime' and schemaname = 'public' and tablename = 'mesa_reservas'
     ) then
    alter publication supabase_realtime add table public.mesa_reservas;
  end if;
end $$;

-- ============================================================
-- 12) COMPROVANTE DE PAGAMENTO DE MESA (Feijoada do Bloco)
-- ============================================================
-- Quem registra o pagamento de uma mesa (ver registrar_pagamento_mesa, seção 11) pode anexar
-- o comprovante (ex.: print do PIX). Reaproveita o MESMO bucket de Storage 'comprovantes' já
-- criado na seção 7 — as policies de lá já liberam insert/select pra QUALQUER usuário aprovado
-- (não só admin), que é exatamente quem pode chamar esta função, então não precisa de bucket
-- nem de policy novos aqui.
alter table public.mesa_reservas
  add column if not exists comprovante_path text;

-- "create or replace" não troca a assinatura de uma função existente, ele cria uma SEGUNDA
-- função com o mesmo nome — com as duas no banco, uma chamada com os 5 argumentos antigos fica
-- ambígua ("Could not choose the best candidate function"). Por isso dropamos a versão de 5
-- parâmetros antes de recriar com o 6º (comprovante, opcional).
drop function if exists public.registrar_pagamento_mesa(text, int, text, date, numeric);

create or replace function public.registrar_pagamento_mesa(
  p_project text,
  p_numero int,
  p_status text,
  p_data_pagamento date,
  p_valor_pago numeric,
  p_comprovante_path text default null
)
returns void
language plpgsql
security definer set search_path = public
as $$
begin
  if not exists (select 1 from public.profiles where id = auth.uid() and status = 'approved') then
    raise exception 'Apenas usuários aprovados podem registrar pagamento de mesa.';
  end if;
  if p_status not in ('reservada','paga') then
    raise exception 'status inválido';
  end if;

  update public.mesa_reservas
    set status = p_status, data_pagamento = p_data_pagamento, valor_pago = coalesce(p_valor_pago,0),
        -- não manda comprovante novo (ex.: só mudou o status) preserva o que já estava anexado
        comprovante_path = coalesce(p_comprovante_path, mesa_reservas.comprovante_path),
        lancado_por_user_id = auth.uid(),
        lancado_por_email = coalesce((select email from public.profiles where id = auth.uid()), ''),
        updated_at = now()
    where project_id = p_project and numero = p_numero;

  if not found then
    raise exception 'Essa mesa ainda não tem reserva — não é possível registrar pagamento.';
  end if;
end;
$$;

-- ============================================================
-- 13) TROCAR MESA DE LUGAR (Feijoada do Bloco)
-- ============================================================
-- Move uma reserva (reservada OU paga) de uma mesa pra outra que esteja livre, mantendo todo o
-- resto igual (nome, telefone, pessoas, status, pagamento, comprovante, quem reservou/lançou).
-- Liberado pro admin do domínio OU pra quem fez o ÚLTIMO lançamento de pagamento daquela mesa
-- específica (mesmo critério de quem já pode registrar pagamento — ver registrar_pagamento_mesa).
-- Só o DONO da reserva (sem nenhum lançamento ainda) NÃO pode mover sozinho — nesse caso só admin.
create or replace function public.mover_mesa_reserva(
  p_project text,
  p_numero_origem int,
  p_numero_destino int
)
returns void
language plpgsql
security definer set search_path = public
as $$
declare
  v_lancado_por uuid;
begin
  select lancado_por_user_id into v_lancado_por
    from public.mesa_reservas where project_id = p_project and numero = p_numero_origem;
  if not found then
    raise exception 'Essa mesa não tem reserva — não é possível trocar.';
  end if;

  if public.effective_role(p_project, auth.uid()) is distinct from 'admin'
     and v_lancado_por is distinct from auth.uid() then
    raise exception 'Só um administrador ou quem fez o último lançamento dessa mesa pode trocá-la de lugar.';
  end if;

  if p_numero_destino = p_numero_origem then
    raise exception 'Escolha uma mesa diferente da atual.';
  end if;
  if p_numero_destino < 1 or p_numero_destino > 100 then
    raise exception 'Número de mesa inválido.';
  end if;
  if exists (select 1 from public.mesa_reservas where project_id = p_project and numero = p_numero_destino) then
    raise exception 'Essa mesa de destino já está ocupada — escolha uma mesa livre.';
  end if;

  update public.mesa_reservas
    set numero = p_numero_destino, updated_at = now()
    where project_id = p_project and numero = p_numero_origem;
end;
$$;
