# Correções propostas (experimentais)

Patches para o Hands no commit base 5a5e24a8b7d355547243fb9ff94310ca4ccc5d68. Ainda não integrados ao aplicativo.

- Cliente: valida saída JPEG antes de oferecê-la ao agente. Suíte local: 117 testes passaram após a mudança. Não testa telefone nem conexão real.
- Android: a decisão de instalação Play para alvo agent recusa encaminhamento à tela física quando Shizuku está desconectado ou o display é inválido. Nove verificações isoladas foram executadas compilando a função Kotlin extraída do código, não o app Android completo. O teste JUnit novo e o app completo ainda não compilaram, e outros caminhos e o modo auto não são cobertos.

Nenhuma afirmação de compatibilidade Android 12, foco isolado, segurança de produção ou APK funcionando.
