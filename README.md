# Sistema GVV — ADVEC Curitiba

Sistema separado, só da rede de GVVs, com **banco próprio**: Supabase `ctchnsskqaouihvdjlhv`
(não usa o banco nem os logins do ADVEC). Site: https://gvvadveccuritiba.online

## Área pública (sem login)
- `/` — tela inicial: **Quero fazer parte de um GVV**, **Ver GVVs perto de mim**, **Login supervisor**, e **Login ADM** (pequeno, canto direito).
- `/participar` — formulário "Faça parte de um GVV" (nome, telefone, idade, estado civil, sexo, membro, endereço/CEP, número).
- `/ficha` — Ficha de Recepção de Membro (recadastramento). CEP preenche o endereço sozinho.
- `/mapa` — só o mapa. Busca por CEP ou "Perto de mim" (GPS). Mostra GVVs mais próximos com distância.
  Localização aproximada (~150 m), sem endereço nem anfitrião.

Identidade: PDF "IDENTIDADE GVV" — azul #2B77E4, lima #C1ED28, creme #F9F4EB, preto.
Fontes: Arlen → Anton (web), Helvetica Now Display → Inter Tight (web).

## Área logada
- **GVVs** — rede, candidatos, avaliação, conexão líder × anfitrião pelo mapa, criação de GVV.
- **Mapa · visão geral** — todos os GVVs ativos no mapa.
- **Interessados** — quem preencheu o formulário: WhatsApp, etapa, encaminhar para um GVV, copiar links.
- **Meu GVV** — visão do membro/líder sobre o próprio GVV.
- **Fichas a aprovar** — fichas enviadas em `/ficha`: A aprovar · Aprovadas · Recusadas. Aprovar grava no banco (mesmo CPF = atualiza).
- **Banco de membros** — busca por nome/CPF/celular, abre e edita a ficha, imprime, exporta planilha.
  Precisa rodar uma vez `supabase/membros-ficha-2026-12-21.sql` no SQL Editor.
- **Acessos** (ADM): botão *+ Novo acesso* cria login com e-mail e senha e escolhe o papel. Papel *Secretaria (só membros da igreja)* vê só Fichas e Banco de membros, sem GVV; entra em `cadastroadveccuritiba.site/login`. Supervisor geral vê GVVs e membros da igreja.
  Precisa rodar uma vez `supabase/acessos-email-senha-2026-12-22.sql` no SQL Editor.

## App do membro (`/membro/`) e gestão da igreja

- `membro/app.js`: app do membro (CPF + senha): notícias, agenda, check-in por QR/código, escalas, departamentos, perfil.
- `membro/gestao.js`: departamentos, eventos, escala, notícias, radar de cores e cartão do membro. O mesmo arquivo roda no app (líder) e no painel `app.html` (equipe).
- `membro/comum.js`: peças comuns, compressão de foto e leitura das escalas do sistema da mídia.
- Banco: rodar uma vez `supabase/app-membro-2026-12-28.sql` (pode repetir). Plano em `docs/PLANO-APP-MEMBRO.md`.
- Testes do banco (só em cópia local): `supabase/testes/app-membro.test.sql`.
- Mudou algo em `membro/`? Suba o `?v=` nos HTML e em `membro/sw.js`, e a versão do cache em `membro/sw.js`.

## Deploy (Hostinger)
Subir os arquivos em `public_html`. O app fica em `app.html`; o `index.php` entrega ele e troca a prévia do link
(WhatsApp) conforme o domínio: `gvvadveccuritiba.online` = GVV; `cadastroadveccuritiba.site` (ou qualquer outro) =
"Cadastro de membros" (`og-cadastro.png`) e o site mostra só a ficha de membro. Não deixar `index.html` no servidor.

## Deploy antigo (Netlify)
Sem build. Publica a pasta inteira (`netlify.toml` → `publish = "."`).
1. Netlify → Add new site → Deploy manually → arrastar esta pasta `gvv-sistema`.
   (ou criar repositório próprio no GitHub e ligar no Netlify).
2. Supabase → Authentication → URL Configuration: adicionar o domínio novo
   em **Redirect URLs** (para login por e-mail/recuperar senha funcionar).

## Banco novo (primeira vez)
1. Supabase → Authentication → Users → Add user (seu e-mail + senha, "Auto Confirm User").
2. SQL Editor → New query → colar `supabase/GVV_BANCO_NOVO.sql` inteiro → Run.
   Cria tudo vazio e transforma esse usuário em ADM geral.
3. Authentication → URL Configuration → Site URL `https://gvvadveccuritiba.online`
   e Redirect URLs `https://gvvadveccuritiba.online/**`.

## SQL (histórico, banco antigo)
**Rodar uma vez:** `supabase/gvv-publico-2026-10-18.sql` (Supabase → SQL Editor).
Cria a tabela `gvv_interests` + funções `gvv_submit_interest` e `gvv_public_map`.
Sem isso o formulário não envia e o mapa público fica vazio.
As outras migrações `supabase/gvv-*.sql` já estão aplicadas.

## Observação
Código copiado do `advec-sistema` em 2026-10-18. Correções feitas lá não aparecem aqui
automaticamente (e vice-versa).
