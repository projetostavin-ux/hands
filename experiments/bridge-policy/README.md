# Protótipo local de política — ponte Android

Este diretório contém um protótipo **original** e isolado para exercitar regras de autorização de uma possível ponte Android. Não usa nem copia código do Hands.

## O que é (e o que não é)

- É somente um avaliador de política Python em memória, acompanhado de testes unitários.
- **Não é um app Android** e não se conecta a Android, Shizuku, Toqi, rede ou qualquer dispositivo.
- **Não prova que qualquer fluxo funcione no Android** e não executa ações: `authorize()` apenas avalia uma proposta e devolve uma decisão.
- **Não está pronto para uso em segurança ou produção.** Os sinais de Shizuku e integridade são valores booleanos fornecidos pelo chamador de teste, não verificações reais ou atestadas.

## Regras exercitadas

- Inicia desligado; só uma concessão explícita cria uma lease em memória.
- Lease baseada em relógio monotônico, duração positiva limitada a 15 minutos; expiração nega a próxima avaliação e não reativa a política.
- O pacote precisa estar numa allowlist explícita e ser o mesmo da lease.
- O display precisa ter sido selecionado explicitamente, ser secundário (`id > 0`) e corresponder ao display da lease; o display `0` é sempre negado.
- Ausência da condição de Shizuku ou da condição de integridade do alvo nega a concessão ou a operação.
- `stop()` revoga imediatamente a lease. O protótipo não tem fila, repetição nem reenvio automático.
- Nenhum estado ou informação é persistido em disco; não há logs de dados de execução.

## Executar testes

Requer apenas Python 3 e sua biblioteca padrão:

```sh
python3 -m unittest -v
```

Arquivos: `policy.py` (política) e `test_policy.py` (testes). Nenhuma dependência externa, instalação, serviço ou acesso ao dispositivo é necessário.
