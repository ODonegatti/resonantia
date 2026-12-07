# Matriz de Riscos Jurídicos, Direitos Autorais e Mitigações — RESONANTIA

> **Aviso:** Este documento é um mapeamento técnico-jurídico para engenharia de produto e portfólio de software. Ele não constitui aconselhamento jurídico formal; antes de publicar comercialmente uma instância aberta ao público, recomenda-se revisão por advogado especializado em propriedade intelectual e direito digital.

---

## 1. Visão Geral do Modelo de Risco

O RESONANTIA permite jogar fases rítmicas a partir de:
1. **Setlist Oficial (Demo CC0):** faixas em Creative Commons Zero (`CC0 1.0`) pré-embarcadas no repositório.
2. **Arquivos locais (`MP3 / WAV / OGG`):** enviados pelo próprio usuário para jogar imediatamente em sua sessão local e, opcionalmente, entrar na fila de revisão (`PENDING_REVIEW`).
3. **Importação por link do TikTok:** extração assíncrona de áudio para análise e revisão.

Cada vetor possui implicações distintas sob a legislação brasileira (**Lei nº 9.610/1998 — LDA**, **Lei nº 12.965/2014 — Marco Civil da Internet** e **Lei nº 13.709/2018 — LGPD**) e normas internacionais (**DMCA 17 U.S.C. § 512**).

---

## 2. Mapeamento Jurídico Detalhado

| Área / Vetor | Fundamento Legal / Contratual | Nível de Risco em Deploy Público | Mitigação Implementada / Recomendada |
| :--- | :--- | :---: | :--- |
| **1. Áudio protegido redistribuído no Setlist público** | **LDA art. 29 / art. 7º** e **Copyright Act § 106**: armazenamento persistente + streaming público via `GET /api/tracks/{sha256}/audio` sem licença do titular configura reprodução e comunicação ao público não autorizadas. | **Alto** (se aberto sem curadoria) | **Quarentena obrigatória (`MODERATION_REQUIRE_APPROVAL=true`):** envios da comunidade entram como `PENDING_REVIEW`, não aparecem no catálogo público nem liberam áudio público sem aprovação do Administrador (`Curadoria`). Só aprovar faixas **CC0 / Domínio Público / licenciadas / autorizadas**. |
| **2. Perda parcial de Safe Harbor editorial** | **Marco Civil art. 19** e **DMCA § 512(c)**: provedores neutros têm proteção condicionada à inexistência de controle editorial ativo prévio e ao atendimento rápido de remoções. Aprovar faixas manualmente cria responsabilidade editorial sobre o Setlist aprovado. | **Médio–Alto** | Tratar o **Setlist público** como catálogo estritamente curado pelo administrador (exigindo licença livre/comprovável) e manter processo explícito de remoção + blocklist ([DMCA_AND_TAKEDOWN.md](./DMCA_AND_TAKEDOWN.md)). |
| **3. Playback local em sessão privada (`RAM` / `File`)** | **LDA art. 46, II**: cópia privada/transitória para uso próprio do usuário sem intuito de lucro e sem redistribuição a terceiros. | **Baixo** | Para upload de arquivo local sem aprovação pública: o áudio toca diretamente do `File` local em memória no navegador do jogador, sem endpoint público `/audio` para terceiros, usando apenas token efêmero HMAC (`chartAccessToken`) para ler o beatmap daquela sessão. |
| **4. Extração automatizada via links do TikTok** | **Termos de Serviço do TikTok** (proibição de scraping/extração automatizada fora das APIs oficiais) + direitos fonomecânicos dos áudios publicados por criadores. | **Alto** (em produção aberta) | **Feature flag dedicada (`TIKTOK_IMPORT_ENABLED`):** manter habilitada **apenas para laboratório/uso local pessoal** e **desativada (`false`) em deploy público na internet**. Além disso, extração limita duração (`<= 600s`) e tamanho (`<= 30 MB`) via pré-checagem e entra obrigatoriamente em quarentena para revisão quando enviada por terceiros. |
| **5. Metadados ocultos, polyglots e payloads maliciosos** | Segurança computacional e responsabilidade civil por distribuição acidental de artefatos adulterados (capas de álbum com scripts, streams ocultos, bombas de descompressão). | **Alto** (se servido bruto) | **Pipeline CDR obrigatório (`CDR_ENABLED=true`):** `ffprobe` valida duração e stream de áudio; `ffmpeg` re-encoda para MP3 limpo (`-vn -sn -dn -map 0:a:0 -map_metadata -1 -id3v2_version 0 -fflags +bitexact`). Nunca armazenar nem servir o arquivo original do usuário. |
| **6. Privacidade e Proteção de Dados (LGPD)** | **LGPD (Lei 13.709/2018):** minimização, finalidade e segurança de dados pessoais. | **Baixo** | **Zero contas, e-mails, senhas de jogadores ou JWT:** rankings usam apenas `player_tag` pseudônima; IPs em Rate Limit residem apenas em Redis com TTL curto (`60s`); login admin restrito ao operador com cookie `HttpOnly` e sessão em Redis (`ADMIN_SESSION_TTL_SEC`). |

---

## 3. Fluxo de Responsabilidade e Boas Práticas de Operação

### 3.1. Declaração do Usuário no Envio
Antes de habilitar o envio no navegador (`Nova Música`), o usuário precisa marcar o checkbox obrigatório confirmando que detém direitos ou autorização sobre o áudio utilizado e está ciente de que publicações no Setlist dependem de curadoria.

### 3.2. Quarentena e Bloqueio Preventivo (`blocked_track_hashes`)
- Todo envio feito por usuário sem sessão admin entra em `PENDING_REVIEW`.
- Caso o Curador identifique conteúdo protegido por copyright sem licença ou áudio abusivo:
  - Ao recusar via painel **Curadoria** (`Recusar e Bloquear`), a API remove o arquivo sanitizado do disco, marca `REJECTED`, invalida o cache do chart e adiciona o `SHA-256` em `blocked_track_hashes`.
  - Tentativas futuras de reenviar o mesmo arquivo retornam **HTTP 451 (`Unavailable For Legal Reasons`)**.

---

## 4. Perfis de Configuração por Ambiente (`.env`)

| Variável de Ambiente | Ambiente Local / Portfólio Privado | Deploy Público na Internet (Seguro) | Motivo |
| :--- | :---: | :---: | :--- |
| `MODERATION_REQUIRE_APPROVAL` | `true` | `true` | Impede que terceiros publiquem faixas automaticamente no Setlist público. |
| `COMMUNITY_UPLOADS_ENABLED` | `true` | `false` *(ou `true` se aceitar apenas uso local em RAM com monitoramento)* | Em demo pública sem equipe de moderação contínua, desligar uploads de terceiros zera o risco de abuso de disco e copyright. |
| `TIKTOK_IMPORT_ENABLED` | `true` | **`false`** | Evita violação dos Termos de Serviço do TikTok e bloqueio de IP em hospedagem pública. |
| `CDR_ENABLED` | `true` | `true` | Mantém reconstrução anti-polyglot em todo áudio ingerido. |
| `ADMIN_COOKIE_SECURE` | `false` *(HTTP localhost)* | **`true`** *(HTTPS obrigatório)* | Protege o cookie `HttpOnly` da sessão de curadoria em tráfego público. |
| `ADMIN_PASSWORD` / `ADMIN_PASSWORD_HASH` | Senha local | **Obrigatório trocar (`hash` forte)** | Nunca subir instância acessível com senha padrão. |
| `CHART_ACCESS_SECRET` | Segredo local | **Segredo aleatório `>= 32 bytes`** | Garante assinatura HMAC dos tokens temporários de beatmap em revisão. |
