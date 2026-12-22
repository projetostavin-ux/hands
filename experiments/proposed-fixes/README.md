# Correções propostas (experimentais)

Patches para o Hands no commit base 5a5e24a8b7d355547243fb9ff94310ca4ccc5d68. Ainda não integrados ao aplicativo.

- Cliente: valida saída JPEG antes de oferecê-la ao agente. Suíte local: 117 testes passaram após a mudança. Não testa telefone nem conexão real.
- Android: evita fallback de instalação para a tela física quando o alvo solicitado é agent e não há display secundário válido. Inclui teste unitário, mas ele NÃO foi executado, pois a compilação Android não foi concluída. Outros caminhos e modo auto não são cobertos.

Nenhuma afirmação de compatibilidade Android 12, foco isolado, segurança de produção ou APK funcionando.
