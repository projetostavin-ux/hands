# Hands 12 — laboratório de renderização em display virtual (somente emulador)

Projeto independente para observar o comportamento de `OWN_CONTENT_ONLY` no Android 12 (API 31). Não importa, edita, instala nem chama código do Hands. O app de laboratório tem uma única Activity sintética, sem permissões, serviços ou integrações. O nome do flag descreve a configuração solicitada; não é, por si só, uma prova de isolamento.

## Execução controlada

Pré-requisitos: JDK 17, Android SDK com `platforms;android-35`, Build Tools 35.0.0, `adb` no PATH e um emulador Android 12 já iniciado.

1. Confira o serial do AVD com `adb devices` (ex.: `emulator-5554`).
2. A partir desta pasta, defina `ANDROID_SERIAL` e execute o script, por exemplo:

   ```sh
   ANDROID_SERIAL=emulator-5554 ./run-api31-emulator-test.sh
   ```

O script recusa execução sem serial `emulator-N`, se houver qualquer outro dispositivo listado no ADB, ou se o alvo não estiver online, não reportar API 31 e `ro.kernel.qemu=1`. Assim, o caminho prescrito não instala nem executa testes em telefone físico. O wrapper Gradle 8.11.1 e a configuração Android Gradle Plugin 8.9.1 estão isolados neste diretório. Não há workflow remoto; a compilação/teste não é acionada automaticamente.

## O que o teste verifica

- Cria `ImageReader` (320×480, RGBA_8888) e um `VirtualDisplay` com **somente** `VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY`; o `Surface` do leitor é o destino do display.
- Confirma que o display existe, é válido e tem ID maior que zero (o display padrão ID 0 é recusado).
- Consulta `ActivityManager.isActivityStartAllowedOnDisplay` com Intent explícito para a Activity deste laboratório. Se a resposta for negativa, termina antes de iniciar qualquer Activity.
- Faz uma única chamada explícita com `ActivityOptions.setLaunchDisplayId(id)`, confirma o ID observado pela Activity e aguarda o callback `onDraw`. Não há retry, chamada sem opções nem fallback para a tela padrão.
- No `ImageReader`, só aceita um frame recebido depois do callback de desenho, no display solicitado, se um pixel em região sem conteúdo sobreposto corresponder à cor sentinela aleatória daquela execução (com pequena tolerância). Isso reduz falsos positivos por frame vazio/antigo e confirma renderização observável da Activity na superfície capturada; não é prova de isolamento.
- Registra callbacks de foco, view focada, visibilidade do IME e estado observável do `InputMethodManager`. O teste não exige que a janela obtenha foco; esses dados são telemetria, não prova de isolamento da tela ou do teclado.

A Activity mostra apenas conteúdo sintético, mantém um campo desabilitado e não solicita foco de texto, não digita, não chama `showSoftInput` e não troca o IME. O teste não liga acessibilidade, Shizuku, rede ou controle de dispositivos.

## Limites

É um teste funcional instrumentado de renderização em um emulador/API específico, não prova de isolamento contra outros apps, do sistema, do IME ou de dispositivos físicos. Ver o ID correto, receber `onDraw`, capturar o pixel sentinela ou observar foco prova apenas esse comportamento da Activity do próprio laboratório; não demonstra que outros conteúdos não possam aparecer ou ser acessados no display. O comportamento de displays virtuais depende do framework, permissões do host e imagem/configuração do emulador; criação ou início bloqueado é falha explícita, não evidência positiva nem motivo para tentar outro display. Leituras de foco/IME são pontuais e não demonstram privacidade/isolamento global. Este artefato ainda não foi compilado nem executado; não há resultado experimental a afirmar.
