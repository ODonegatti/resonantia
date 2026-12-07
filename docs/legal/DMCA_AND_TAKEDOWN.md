# Política de Remoção de Conteúdo e Direitos Autorais (Notice & Takedown / DMCA)

O **RESONANTIA** respeita direitos autorais e conexos (Lei nº 9.610/1998 no Brasil, Marco Civil da Internet — Lei nº 12.965/2014 e DMCA — 17 U.S.C. § 512).

O Setlist oficial é distribuído exclusivamente com faixas sob licença **Creative Commons Zero (`CC0 1.0`)**. Caso uma instância esteja operando com curadoria aberta e você identifique qualquer faixa, título ou metadado que viole seus direitos autorais, siga o procedimento abaixo para remoção imediata.

---

## 1. Como Enviar uma Solicitação de Remoção

Envie uma notificação formal ao administrador responsável pela instância contendo **todos** os itens abaixo:

1. **Identificação do titular ou representante legal:** nome completo, organização (se aplicável) e meio de contato válido (e-mail).
2. **Identificação da obra protegida:** nome da música, autor/intérprete original ou link oficial/ISRC que comprove a titularidade.
3. **Identificação do conteúdo no RESONANTIA:** título exato exibido no Setlist (ou URL completa / identificador da faixa no catálogo).
4. **Declaração de boa-fé:** afirmação expressa de que o uso contestado não foi autorizado pelo titular dos direitos, por seu representante ou pela lei.
5. **Declaração de veracidade e assinatura:** confirmação de que as informações prestadas são verdadeiras e que o signatário é o titular ou está legalmente autorizado a agir em nome deste.

---

## 2. Procedimento Operacional do Administrador (Curadoria)

Ao receber uma notificação válida ou identificar preventivamente risco autoral:

1. Acessar o site e abrir o menu **Curadoria** com as credenciais administrativas (`POST /api/admin/auth/login`).
2. Localizar a faixa contestada na aba **Pendentes** ou **Aprovadas**.
3. Acionar **Recusar e Bloquear** informando o motivo no registro (ex.: `DMCA takedown / titular sem autorização`):
   - A API (`POST /api/admin/tracks/{sha256}/reject` com `blockHash: true`) executa de forma atômica:
     1. Atualiza `moderation_status` para `REJECTED` e registra `reviewed_at` e `rejection_reason`.
     2. Remove imediatamente o arquivo de áudio MP3 sanitizado do volume `/data/uploads`.
     3. Remove caches de chart e ranking associados no Redis.
     4. Insere o hash criptográfico `SHA-256` na tabela `blocked_track_hashes`.
4. **Bloqueio de reenvio:** qualquer nova tentativa de upload ou importação do mesmo áudio será recusada com **HTTP 451 (`Unavailable For Legal Reasons`)**.
5. **Prazos alvo:** solicitações completas são processadas com remoção preventiva imediata em até **24–48 horas**.

---

## 3. Registro de Auditoria (Modelo Interno)

Para fins de rastreabilidade pelo operador da instância, recomenda-se registrar localmente em livro/ticket de incidentes:

- Data e hora do recebimento da notificação
- Identificador `track_sha256` bloqueado
- Solicitante (sem expor dados pessoais em logs públicos)
- Data/hora da execução de **Recusar e Bloquear** e confirmação ao notificante
