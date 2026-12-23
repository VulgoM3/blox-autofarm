# Blox Fruits Auto Farm (Nyx Farm)

Script único em Luau com GUI para Blox Fruits (autofarm com escolha de item e modo de alvo + extras).

## Loadstring

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/VulgoM3/blox-autofarm/main/blox_autofarm.lua"))()
```

## Recursos

- **Farm**: alvo `Mob mais próximo`, `Mob específico` ou `Quest (maior disponível)`; item `Soco`, `Espada`, `Arma` ou `Fruta` (com item específico da mochila ou `Auto`).
- **Frutas**: fruit sniper da loja com checagem de Beli e cooldown de 15s.
- **Baús**: coleta automática do baú mais próximo (desligue o farm antes).
- **Extras**: auto `AddPoint`, Auto Ken, Auto Buso, ESP de mobs/jogadores/frutas e anti-AFK.
- **Config**: salva/carrega em `BF_AutoFarm_config.json` e botão de unload.
- Atalhos: `RightShift` esconde/mostra a GUI; `×` para tudo e limpa conexões/threads/hook.

## Observações

- Dados de quests/mobs/spawns do snapshot de 2026-12-23 (tabelas `Data.sea1/sea2/sea3`, `Data.spawns` e `Data.kills` no topo do script) — se o jogo mudar IDs ou nomes, edite as tabelas.
- Verificação estática: `scan_script.py` 0 HIGH, sintaxe OK. Teste em jogo (hitId, voo em distância longa e 30 min sem kick) é necessário no seu executor.
