<div align="center">

<img src="immagini/copertina.png" alt="Velocità Rete" width="100%">

# 📶 Velocità Rete

**Upload e download nella barra dei menu del Mac. Con l'hotspot dell'iPhone, anche operatore, tipo di rete, segnale e batteria del telefono.**

![Versione](https://img.shields.io/badge/versione-2.4.1-0D8C9E)
![macOS](https://img.shields.io/badge/macOS-13%2B-000000?logo=apple&logoColor=white)
![Swift](https://img.shields.io/badge/Swift-AppKit-F05138?logo=swift&logoColor=white)
![Dipendenze](https://img.shields.io/badge/dipendenze-nessuna-2ea44f)
![Lingua](https://img.shields.io/badge/lingua-italiano-009246)

[Cosa fa](#-cosa-fa) · [Come si legge](#-come-si-legge) · [Installazione](#-installazione) · [Come funziona](#%EF%B8%8F-come-funziona) · [Novità](#-novità) · [I prompt usati](#-i-prompt-che-lhanno-creato)

</div>

---

## ✨ Cosa fa

| | |
|---|---|
| ↕️ **Upload e download** | Su due righe, con larghezza fissa: la barra non si muove quando cambiano i numeri. |
| 📶 **Segnale dell'iPhone** | Con l'hotspot mostra le tacche e il tipo di rete: 5G, 4G, LTE, 3G, EDGE, GPRS. |
| 🏷️ **Operatore** | Il nome dell'operatore, ricontrollato ogni 5 minuti e quando cambia il tipo di rete. |
| 🔋 **Batteria dell'iPhone** | Linea sottile sotto le tacche, o sotto il satellite: verde in carica, rossa dal 20% in giù. |
| 🌍 **Roaming** | Segnale giallo se sei su una rete estera. |
| 🛰️ **Senza campo** | Un satellite al posto di velocità e segnale, con sotto la batteria dell'iPhone. |
| 🚫 **Senza connessione** | Le frecce restano, grigie con una sbarra rossa: il menu si apre sempre. |
| ∑ **Conteggi** | Nel menu: velocità massime e dati scaricati e inviati. |
| 👁️ **Velocità a scelta** | Dal menu puoi togliere i numeri: restano le frecce, che si colorano quando passano dati. |
| 🚀 **Solo con traffico intenso** | Dal menu: di solito vedi le frecce, i numeri compaiono da soli sopra 2 MB/s in download o 800 KB/s in upload e spariscono quando il traffico cala. |
| 🪶 **Leggero** | Si aggiorna ogni 2 secondi, ogni 4 a batteria, e si ferma a schermo spento. |

> [!NOTE]
> Le velocità arrivano dai contatori del Mac: **non genera traffico** per misurarle. Solo con l'hotspot, per trovare l'operatore, fa tre piccole domande DNS a OpenDNS e Team Cymru: ricevono l'indirizzo Internet della connessione.

---

## 👀 Come si legge

<img src="immagini/stati.png" alt="Tutti i casi" width="70%">

| Nella barra | Significato |
|---|---|
| `6,2 M` ↑ verde | **Upload**, in MB al secondo (`K` = KB al secondo) |
| `38,6 M` ↓ arancione | **Download** |
| Frecce grigie | Non passa niente |
| Tacche con `5G` e operatore | Il Mac usa l'**hotspot** dell'iPhone |
| Linea sotto le tacche o il satellite | **Batteria dell'iPhone** |
| Tacche gialle | **Roaming** |
| 🛰️ Satellite | L'iPhone **non ha campo** |
| Frecce grigie con la sbarra rossa | Il Mac **non è collegato** a nessuna rete |

**Numeri nella barra:** sempre ("Mostra la velocità nella barra"), solo quando servono ("Mostra solo con traffico intenso") o mai, se sono spente tutte e due. Per comparire servono circa 4-8 secondi di traffico alto, per sparire circa 10 secondi di calma. Le soglie sono in `struct Forte`, in `main.swift`.

**Senza i numeri:** sopra con la velocità, sotto senza. Con l'hotspot le frecce stanno sopra le tacche basse e non occupano spazio in più.

<img src="immagini/senza-velocita.png" alt="Con e senza la velocità" width="80%">

**Senza connessione:** rete ferma, al lavoro, nessuna rete. La sbarra rossa compare quando manca il collegamento (Wi-Fi, cavo o iPhone); se sei collegato ma Internet non risponde, le frecce restano normali.

<img src="immagini/senza-rete.png" alt="Rete ferma, al lavoro e senza connessione" width="60%">

---

## 📦 Installazione

**Serve:** macOS 13 o più recente e gli strumenti per sviluppatori di Apple.

```bash
xcode-select --install          # solo la prima volta, se non li hai
git clone https://github.com/fabiopatimo02/velocita-rete.git
cd velocita-rete
./installa.sh
```

L'installazione compila l'app, la mette in `~/Applications` e la accende. Si riapre da sola all'accensione del Mac; si spegne dal menu.

> [!TIP]
> Se usi **ho.**, che passa dalla rete Vodafone, spunta la voce nel menu per vedere il nome giusto.

**Toglierla:** `./disinstalla.sh` (la sposta nel Cestino).

---

## ⚙️ Come funziona

```mermaid
flowchart LR
    A[Contatori di rete del Mac] -- ogni 2 s --> D[Velocità Rete<br>barra dei menu]
    B[iPhone vicino] -- Bluetooth: rete, tacche, batteria --> D
    C[DNS] -- operatore, solo con l'hotspot --> D
```

| File | Cosa fa |
|---|---|
| [`main.swift`](main.swift) | Tutta l'app: legge i contatori, ascolta l'iPhone, trova l'operatore, disegna l'icona e il menu. |
| [`installa.sh`](installa.sh) | Compila l'app, la firma e la accende. |

**Prove:**

```bash
APP="$HOME/Applications/Velocità Rete.app/Contents/MacOS/VelocitaRete"
"$APP" --demo       # fa vedere tutti i casi nella barra
"$APP" --forte      # controlla quando compaiono e spariscono i numeri
"$APP" --hotspot    # legge l'iPhone vicino e controlla il roaming
```

**Il roaming è dedotto**, perché l'iPhone non lo comunica: l'app guarda il fuso orario e il paese della rete, dando per scontato che la SIM sia **italiana**.

---

## 🆕 Novità

| Versione | Data | Cosa è arrivato |
|---|---|---|
| **2.4.1** | 29/12/2026 | Icone del menu tutte della stessa grandezza e centrate, con le scritte allineate |
| **2.4** | 28/12/2026 | Senza connessione l'icona non sparisce più: frecce con la sbarra rossa, e il menu si apre sempre |
| **2.3** | 25/12/2026 | Opzione "Mostra solo con traffico intenso": i numeri compaiono da soli quando download o upload sono alti |
| **2.2** | 23/12/2026 | Opzione per nascondere i numeri e lasciare solo le frecce; download arancione |
| **2.1.2** | 22/12/2026 | Batteria dell'iPhone anche sotto il satellite, quando non c'è campo |
| **2.1.1** | 20/12/2026 | Upload sopra e download sotto; il nome dell'operatore viene ricercato finché non si trova |
| **2.1** | 19/12/2026 | Roaming, satellite senza campo, batteria dell'iPhone, icona nascosta senza rete, consumi ridotti |
| **2.0** | 19/12/2026 | Hotspot dell'iPhone: tacche, tipo di rete e operatore |
| **1.0** | 19/12/2026 | Upload e download su due righe |

---

## 💬 I prompt che l'hanno creato

Il progetto è nato chiedendo le cose a Claude, una alla volta. Questi sono i messaggi principali, in ordine:

<details>
<summary><b>Mostra i 10 prompt</b></summary>

1. se il mac è connesso via hotspot dall'iphone, mostrami anche con quale operatore e a che "G" sta andando (5G, 4G, 3G, LTE, EDGE, GPRS)
2. metti a destra icona del segnale e operatore rispetto alla velocità di download e upload
3. quando non c'è campo al posto dell'icona del segnale metti l'icona del satellite, come da iOS
4. sempre e solo in quel caso, fa sparire anche la velocità di download e upload. Fai così anche quando il mac non è connesso a nessuna rete (wifi o ethernet)
5. se è in roaming, colora di giallo l'icona del campo
6. sotto l'icona del campo mettimi una linea sottile che sta a significare la percentuale della batteria
7. scambia la posizione di download e upload
8. mostrami l'opzione se mostrare o meno la velocità, poi modifica il colore del download da blu ad arancione
9. quando non compaiono i numeri metti le frecce accanto
10. ho deciso di far comparire una icona anche quando non c'è connessione, quindi di non far sparire le frecce, in modo tale da avere sempre un modo per vedere il sottomenu

</details>

> [!IMPORTANT]
> I dati dell'iPhone arrivano da una parte di macOS non documentata, che può cambiare con gli aggiornamenti: in quel caso le velocità continuano a funzionare, il segnale no.

---

<div align="center">
<sub>Fatto su un Mac, in italiano, con Claude Code. Licenza MIT.</sub>
</div>
