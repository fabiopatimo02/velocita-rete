#!/bin/bash
# Chiude Velocità Rete e la sposta nel Cestino. Per non lasciare l'avvio automatico, prima spegnilo dal menu dell'icona.
pkill -x VelocitaRete
mv "$HOME/Applications/Velocità Rete.app" "$HOME/.Trash/" 2>/dev/null
echo "✓ Tolta (è nel Cestino)."
