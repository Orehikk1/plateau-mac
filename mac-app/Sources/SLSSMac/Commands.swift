import Foundation

/// Every control the original SL-SS-GUI puts in front of an operator, and
/// what this app can do about it.
///
/// The list is taken from the vendor's own `comp.mod`, which carries the
/// complete front-panel component tree with the author's German captions —
/// see `ORIGINAL-UI.md` §3. Nothing here was guessed from a screenshot.
///
/// A control appears in this app even when we cannot drive it. It renders
/// greyed and does not respond, and its reason says exactly what is missing.
/// A control the operator can see but not press is honest; a control silently
/// absent hides how much of the instrument is actually reproduced.
enum Command: String, CaseIterable, Identifiable {

    // Charger — Steuerung
    case modeLow            // Modus 0,6A
    case modeHigh           // Modus 2A
    case chargeOn           // Laden EIN
    case chargeOff          // Laden AUS
    case readSLVersion      // SL-Version:

    // Electronic load — Entladen
    case dischargeStart     // Entladen START
    case dischargeStop      // Entladen STOP
    case allStop            // Alles STOP

    // Cell scan
    case cellScan           // Manueller Zellen Scan
    case channelUp          // Kanal +
    case channelDown        // Kanal −

    // Cycle mode — Zyklen
    case cycleStart
    case cycleStop
    case cycleReset
    case balanceReset       // Balanc-Zeit Reset

    // Reanimation
    case reanimateStart     // Reanimieren START
    case reanimateStop      // Reanimieren STOP

    // Diagnostic reads
    case readR3
    case readR4

    var id: String { rawValue }

    /// What this app can do with the control.
    enum Availability {
        /// A confirmed wire command goes out.
        case wire(String)
        /// More than one command in a fixed order.
        case sequence([String])
        /// No device command exists — the app performs it itself.
        case software
        /// The command exists but we cannot form it. Greyed.
        case unknown(String)
        /// The command is known and deliberately not implemented. Greyed.
        case withheld(String)
    }

    /// Recovered from `comp.mod`, where every command is a plain ASCII
    /// `$Const`, most of them sitting beside the vendor's own German label —
    /// `SSA33` next to "SS EIN", `SSA32` next to "SS AUS". `M0` and `M1` were
    /// independently confirmed from captured traffic first, which corroborates
    /// the rest. The same fifteen strings appear in all five published builds
    /// between 2015 and 2018, so the vocabulary is closed.
    var availability: Availability {
        switch self {
        case .modeLow:  return .wire("M0")
        case .modeHigh: return .wire("M1")

        // Charging on is a sequence. The button labelled "Laden EIN" emits
        // STA; LE is not on any button at all — it hangs off a delay chain
        // (a jump to "Wart02" plus a monoflop). Captured traffic shows
        // SSA32, STA, then LE about 2.1 s later. The leading SSA32 is an
        // interlock: the load is stopped before the charger engages.
        case .chargeOn:  return .sequence(["SSA32", "STA", "LE"])
        case .chargeOff: return .wire("LA")

        // The original turns the charger off before it starts the load:
        // `LA`, then `SSA33` about two seconds later (2026-10-18 recording).
        // Without the `LA`, pressing START while charging would run the load
        // and the charger together.
        case .dischargeStart: return .sequence(["LA", "SSA33"])
        case .dischargeStop:  return .wire("SSA32")
        case .allStop:        return .sequence(["SSA32", "LA"])

        // The scan is just an R2 read on demand. The author labels the block
        // "Manuel Zellen Scan (R2)" in his own diagram, so there was never a
        // separate command to find — the button forces the cell read that
        // otherwise happens once a minute.
        case .cellScan:
            return .wire("R2")

        // The Kanal stepper is a display selector in the original, not a
        // command. It picks which cell the "Zelle :" field reads out. Nothing
        // goes on the wire; the app moves the selection itself.
        case .channelUp, .channelDown:
            return .software

        // R3. The author annotates its receive branch with the fields it
        // brings back — "SL-AUS", "SL-Modus 0/1 (0,6A / 2A)", "Spannungs
        // Ausgabe / LADEN" — and labels the button that reads it
        // "SL-Version lesen". So R3 is the SL02's own status and version read.
        // The reply has never been seen, so what comes back is shown raw on
        // the System page rather than parsed into fields we cannot verify.
        case .readSLVersion:
            return .wire("R3")

        // Cycle mode sequences commands we already have. What is missing is
        // the signal that tells the sequencer a balance phase has finished:
        // the original shows a Balanc-Zeit bar, and no decoded field carries
        // it. Sequencing blind would leave a pack on a charger unattended.
        case .cycleStart, .cycleStop, .cycleReset, .balanceReset:
            return .unknown("Cycle mode needs the balance-complete signal, and no decoded field carries it yet. Running the sequence blind would leave a pack charging unsupervised.")

        // MRE starts reanimation; the hardware ends it by itself (recorded
        // 2026-10-18, no MRA sent). MRA stops it early. Needs the vendor's
        // red cable; enabled 2026-10-20 with the owner at the bench (M13).
        case .reanimateStart:
            return .wire("MRE")
        case .reanimateStop:
            return .wire("MRA")

        case .readR3: return .wire("R3")
        case .readR4: return .wire("R4")
        }
    }

    /// True when pressing the control does something.
    var isEnabled: Bool {
        switch availability {
        case .wire, .sequence, .software: return true
        case .unknown, .withheld: return false
        }
    }

    /// Why a disabled control is disabled, for its tooltip.
    var disabledReason: String? {
        switch availability {
        case .unknown(let why), .withheld(let why): return why
        default: return nil
        }
    }

    /// What actually goes on the wire, in order.
    var wireSequence: [String] {
        switch availability {
        case .wire(let c): return [c]
        case .sequence(let c): return c
        default: return []
        }
    }

    /// English wording. Where the vendor published an English build
    /// (SL-GUI V2.03e) their own wording is used rather than a translation of
    /// ours — see `ORIGINAL-UI.md` §5.
    var title: String {
        switch self {
        case .modeLow: return "mode = 0.6 A"
        case .modeHigh: return "mode = 2 A"
        case .chargeOn: return "charge ON"
        case .chargeOff: return "charge OFF"
        case .readSLVersion: return "Read SL version"
        case .dischargeStart: return "START"
        case .dischargeStop: return "STOP"
        case .allStop: return "Stop everything"
        case .cellScan: return "Scan cells"
        case .channelUp: return "+"
        case .channelDown: return "−"
        case .cycleStart: return "START"
        case .cycleStop: return "STOP"
        case .cycleReset: return "RESET"
        case .balanceReset: return "Reset"
        case .reanimateStart: return "START"
        case .reanimateStop: return "STOP"
        case .readR3: return "Send R3"
        case .readR4: return "Send R4"
        }
    }

    /// The vendor's original German caption, shown as a subtitle so an
    /// operator coming from the Windows app can map the two.
    var originalCaption: String? {
        switch self {
        case .modeLow: return "Modus = 0,6A"
        case .modeHigh: return "Modus = 2 A"
        case .chargeOn: return "Laden EIN"
        case .chargeOff: return "Laden AUS"
        case .readSLVersion: return "SL-Version:"
        case .dischargeStart: return "Entladen START"
        case .dischargeStop: return "Entladen STOP"
        case .allStop: return "Alles STOP"
        case .cellScan: return "Manueller Zellen Scan"
        case .cycleStart, .cycleStop, .cycleReset: return nil
        case .balanceReset: return "Balanc-Zeit Reset"
        case .reanimateStart: return "Reanimieren START"
        case .reanimateStop: return "Reanimieren STOP"
        default: return nil
        }
    }

    /// Actions with real physical consequence get one confirmation.
    ///
    /// Only one, and only here. The SS01 has a 40 V hardware floor, a
    /// 15-second no-poll shutoff, an over-temperature cutoff and a fuse, all
    /// independent of software — so a crashed app cannot over-discharge a
    /// pack, and stacking dialogs on ordinary controls would only train the
    /// operator to dismiss them. See `RULES.md` §10.
    var needsConfirmation: Bool {
        switch self {
        case .dischargeStart, .chargeOn, .reanimateStart: return true
        default: return false
        }
    }
}
