# Protótipo de política de display externo (Android 12)

Protótipo independente e *fail-closed*. Não está integrado ao Hands, Android, Shizuku ou a um aparelho; não envia comandos a nenhuma tela.

## Política

- A seleção inicial exige `ExplicitChoice(uniqueId, widthPx, heightPx)` fornecida explicitamente. Sem escolha, nada é selecionado. O display padrão não é procurado nem usado.
- Só aceita `displayId > 0`, `TYPE_VIRTUAL` (`5` no Android) e `STATE_ON` (`2`), `uniqueId` não vazio e dimensões positivas. `OFF`, `UNKNOWN`, `DOZE` e estados diferentes de `ON` são recusados conservadoramente.
- A identidade fica vinculada ao `displayId`, tipo, `uniqueId` e às dimensões observadas na seleção. Inventários duplicados/ambíguos, remoção, troca de id/identidade e estado inválido recusam a operação.
- `validateForOperation` deve receber o inventário completo recém-lido antes de **cada** operação. O chamador deve interromper a operação ao receber recusa; o protótipo não encaminha a ação.

## Mudança de dimensões

Resoluções podem mudar legitimamente (redimensionamento, rotação ou alteração do modo do display). Mas, sem uma integração que reconheça e autentique a causa da mudança, aceitar uma nova dimensão automaticamente poderia tratar outro contexto/tela como o alvo original. Por isso o protótipo fixa as dimensões como parte da escolha inicial: qualquer alteração, mesmo legítima, interrompe a validação. Só uma nova seleção explícita com o inventário atual pode estabelecer um novo alvo. Se a integração não puder obter dimensões atuais confiáveis, ou houver dúvida sobre qual display foi escolhido, deve recusar; não inferir, migrar ou cair para id `0`.

## Arquivos e testes

- `DisplayGate.kt`: política Kotlin pura, sem dependência de Android.
- `test_display_gate.py`: testes com `unittest`, usando somente Python padrão como modelo executável da política.

Executar: `python3 -m unittest -v test_display_gate.py`.

O compilador `kotlinc` não estava disponível no ambiente; portanto o arquivo Kotlin não foi compilado. Os testes verificam o modelo Python correspondente, não provam compilação nem equivalência automática entre as duas implementações. Para uso real, será necessário integrar cuidadosamente um adaptador Android 12 que leia `Display`/`DisplayManager` atualizados e converta os dados para `DisplayRecord`, além de revisão e testes no aparelho. Este protótipo não autoriza nem implementa toque ou controle de tela.
