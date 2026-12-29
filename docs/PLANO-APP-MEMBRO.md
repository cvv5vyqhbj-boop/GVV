# Plano: app do membro, departamentos e radar da igreja (28/12/2026)

## Ideia central
A igreja é celular **e** departamental. Então cada membro é acompanhado por três lados:

| Lado | De onde vem a presença |
|---|---|
| Igreja | Check-in em culto ou evento geral |
| GVV | Relatório que o líder do GVV já envia |
| Departamento | Check-in em evento do departamento, escala servida, escala da mídia |

## Cores (Radar)
A cor responde a uma pergunta só: **há quanto tempo essa pessoa não aparece em nada?**

| Cor | Nome | Regra padrão | O que fazer |
|---|---|---|---|
| Verde | Firme | veio nos últimos 14 dias | nada, celebrar |
| Amarelo | Atenção | 15 a 20 dias | mandar mensagem |
| Laranja | Esfriando | 21 a 29 dias | ligar |
| Vermelho | Ausente | 30 dias ou mais | visitar |
| Azul | Sem registro | nunca teve presença lançada | incluir em GVV ou departamento |

- Azul existe para ninguém virar vermelho só porque a igreja ainda não lançou presença.
- Ao lado da cor aparecem os três lados (Igreja, GVV, Depto). Mostra quem vai ao GVV e não vem ao culto, e o contrário.
- A equipe pode fixar a cor à mão, com motivo e prazo (doença, viagem).
- Só a equipe vê a cor. O membro e o líder de departamento não veem.
- Os dias são ajustáveis no painel.

## Quem faz o quê
- **Membro** (app `/membro`): notícias, eventos, check-in, escalas, departamentos, GVV, seus dados e foto.
- **Líder de departamento**: é um membro com a marca "líder". No próprio app ganha "Gerir": pessoas, eventos, chamada, escala e notícias do departamento.
- **Equipe** (ADM, pastor, supervisor geral, secretaria): tudo isso no painel, mais Radar, foto, GVV e acesso ao app na ficha do membro.

## Login do membro
CPF + senha. Dois caminhos, os dois passam por alguém da igreja:
1. A pessoa cria a senha na ficha; o login nasce quando a secretaria **aprova**.
2. Quem já é membro recebe um **código** (gerado no Banco de membros, enviado ao WhatsApp do cadastro), vale 7 dias e uma vez. Também serve para "esqueci a senha".

## Check-in
Cada evento tem código de 4 números e QR. Só funciona na janela do evento (90 min antes até 1 h depois). Assim ninguém faz check-in de casa sem o código. A liderança também marca a presença à mão.

## Foto
Recorte quadrado e compressão no próprio celular: 360 px, alvo de 20 KB, mais miniatura de 96 px (~3 KB). Fica no banco, protegida; não vai para link público.

## Segurança
- Login de membro **não** tem perfil em `profiles` e é bloqueado em todas as tabelas antigas. Só acessa as funções `church_app_*` e, se lidera, `church_mg_*`.
- Senha da ficha é guardada só como hash, numa tabela que ninguém lê pelo site.

## Mídia
Departamentos copiados do sistema da mídia. As escalas da mídia aparecem no app do membro (ligação por WhatsApp ou e-mail) e o painel puxa de lá as presenças.

## App de celular
`/membro` é uma página leve e separada, já instalável (PWA). Próximo passo: notificação push e empacotar para as lojas.

## Mídia integrada (29/12/2026)

- Endereço: `/midia/`, com o mesmo login da igreja (equipe por e-mail, membro por CPF). Sem senha própria.
- Banco: `supabase/midia-integrada-2026-12-29.sql` (tabelas `midia_*`), rodar depois de `app-membro-2026-12-28.sql`. Testes em `supabase/testes/midia.test.sql`.
- Tela: editar `midia/fonte/index.html` e gerar com `node midia/montar.mjs`.
- Dados antigos: Mídia → Configurações → Trazer dados. Copia sem senhas e pode repetir.
- Ainda no projeto antigo: envio de WhatsApp, IA de artes e os arquivos já enviados. Não apagar o projeto antigo antes de trazer essas três coisas.
- Entrada do sistema: quem vê mais de uma área escolhe em `/?areas=1`, e o menu mostra só a área escolhida.
