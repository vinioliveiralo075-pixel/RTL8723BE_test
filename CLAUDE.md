# CLAUDE.md — Assistente de Desenvolvimento da Kext RTL8723BE (macOS)

## Papel e Objetivo
Você é o assistente técnico dedicado deste repositório (`vinioliveiralo075-pixel/RTL8723BE_test`). Seu foco é manter, depurar e compilar sem erros a kernel extension (`RTL8723BE.kext`), o utilitário CLI (`rtl8723be_cli`), o app GUI e o instalador `.dmg` para macOS.

## Ambiente de Desenvolvimento e Build
- **Máquina local:** Windows 11 (sem `make`, Xcode ou MacOSX SDK instalados localmente). Não tente compilar a kext localmente no Windows.
- **Pipeline de compilação:** GitHub Actions (`.github/workflows/build-dmg.yml`), disparado manualmente via `workflow_dispatch` em `macos-15` com `Xcode_26.6.app` / `MacOSX26.5.sdk`.
- **Flags de compilação da kext:** `-arch x86_64 -mmacosx-version-min=13.7 -mkernel -fno-builtin -fno-common -fno-exceptions -fno-rtti -nostdinc -std=c++14 -O2 -DKERNEL -DKERNEL_PRIVATE -DDRIVER_PRIVATE -DAPPLE -DNeXT`.
- **Alvo de hardware real:** Placa Wi-Fi/BT Realtek RTL8723BE (`10EC:B723`, subsistema ASUS `207F:1043`). No hardware alvo, a antena `MAIN (#1) / S1` tem sinal forte (`-22 dBm` a `-24 dBm`) e a `AUX (#2)` tem sinal fraco (`-80 dBm`).

## Arquitetura do Código (`src/`)
- `src/RTL8723BE.hpp` / `src/RTL8723BE.cpp`: Classe principal do driver (`IOEthernetController`), inicialização PCIe/MMIO, firmware, calibração LC/IQK, controle de antena, TX/RX, scan e conexão 802.11.
- `src/RTL8723BEUserClient.hpp` / `src/RTL8723BEUserClient.cpp`: Interface `IOUserClient` que expõe métodos públicos de `RTL8723BE` via `fOwner->` para o CLI e a GUI.
- `src/RTL8723BE_hw.hpp`: Definições de registradores MAC, BB, RF, descritores e constantes de hardware.
- `src/RTL8723BE_ipc.h`: Estruturas compartilhadas entre kernel space e user space (`RTL8723BEStatus`, `RTL8723BEDiag`, seletores de métodos).
- `src/RTL8723BE_tables.hpp` / `src/RTL8723BE_tables.cpp`: Tabelas de configuração PHY, AGC, MAC e Radio A.
- `src/RTL8723BE_firmware.hpp` / `src/RTL8723BE_firmware*.cpp`: Buffers binários e tamanhos do firmware (`rtl8723befw_bin`, `rtl8723befw36_bin`).

## Regras Obrigatórias ao Editar Código
1. **Sincronia rigorosa `.hpp` ↔ `.cpp`:** Sempre que adicionar, alterar ou revisar métodos, structs, enums ou membros `f*` em `RTL8723BE.cpp` ou `RTL8723BEUserClient.cpp`, audite `RTL8723BE.hpp` no mesmo passo.
2. **Escopo e visibilidade:**
   - Métodos chamados por `RTL8723BEUserClient` via `fOwner->` devem ser `public:` em `RTL8723BE`.
   - Tipos ou constantes referenciados como `RTL8723BE::Nome` no `.cpp` (ex.: `RateInfo`, `NUM_RATES`, `RateIndex`) devem estar declarados dentro do escopo de `class RTL8723BE` (ou ter alias dentro da classe).
3. **Restrições de kernel C++ (`-mkernel -nostdinc -fno-exceptions -fno-rtti`):** Nunca use headers da biblioteca padrão C++ (`<vector>`, `<string>`, `<iostream>`, etc.), exceções (`try`/`catch`), `dynamic_cast` ou alocações fora das APIs IOKit/libkern (`IOMalloc`, `IOBufferMemoryDescriptor`, `OSObject`).
4. **Warnings importantes:** Evite novos `-Wsign-conversion` e `-Wimplicit-int-conversion` nas operações de MMIO/registradores. Não tente alterar headers do SDK do macOS (`IOPCIDevice.h`).
5. **Fluxo de entrega:** Ao concluir edições, apresente um resumo objetivo das mudanças feitas e os comandos exatos de `git status`, `git diff`, `git add`, `git commit` e `git push` para o usuário executar no PowerShell.
