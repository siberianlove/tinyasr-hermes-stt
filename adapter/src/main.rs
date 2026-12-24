use std::env;
use std::fs::{self, File};
use std::io::{self, Read, Write};
use std::path::PathBuf;
use std::process::{Command, Stdio};

use tinyasr::{Files, Models, Transcription, Word};

const APP_NAME: &str = "tinyasr-hermes-stt";
const DEFAULT_ASR_MODEL: &str = "en-ru-uk.tzf";
const VAD_MODEL: &str = "silero_vad.onnx";

fn eprintln_args() -> ! {
    eprintln!("Usage:");
    eprintln!("  tinyasr-hermes-stt transcribe --input <audio> --output <text> [--language <code|code,code|auto>]");
    eprintln!("    --language: language code(s) to fix — comma-separated for a");
    eprintln!("                subset (e.g. en,ru) — or 'auto' (default) for automatic");
    eprintln!("                detection across all model languages.");
    eprintln!("    Optional: --asr-model <path> --vad-model <path> --ffmpeg <path>");
    eprintln!("  tinyasr-hermes-stt check [--asr-model <path> --vad-model <path>]");
    std::process::exit(1);
}

fn parse_args() -> Result<(String, Vec<(String, Vec<String>)>), String> {
    let args: Vec<String> = env::args().collect();
    if args.len() < 2 {
        return Err("missing command (transcribe/check)".into());
    }
    let cmd = args[1].clone();
    let mut kv: Vec<(String, Vec<String>)> = Vec::new();
    let mut i = 2;
    while i < args.len() {
        let mut key = args[i].clone();
        i += 1;
        // Strip leading --
        if key.starts_with("--") {
            key = key[2..].to_string();
        }
        let mut vals = Vec::new();
        while i < args.len() && !args[i].starts_with("--") {
            vals.push(args[i].clone());
            i += 1;
        }
        kv.push((key, vals));
    }
    Ok((cmd, kv))
}

fn get_arg<'a>(args: &'a [(String, Vec<String>)], key: &str) -> Option<&'a str> {
    args.iter()
        .find(|(k, _)| k.as_str() == key)
        .map(|(_, v)| v.first().map(|s| s.as_str()).unwrap_or(""))
}

fn read_file_bytes(path: &str) -> Result<Vec<u8>, String> {
    fs::read(path).map_err(|e| format!("cannot read {}: {}", path, e))
}

// ── path discovery (mirrors the plugin's paths.py) ───────────────────

fn home_dir() -> PathBuf {
    if let Ok(h) = env::var("HOME") {
        return PathBuf::from(h);
    }
    if let Ok(h) = env::var("USERPROFILE") {
        return PathBuf::from(h);
    }
    PathBuf::from(".")
}

fn data_root() -> PathBuf {
    if let Ok(h) = env::var("TINYASR_HOME") {
        return PathBuf::from(h);
    }
    if cfg!(windows) {
        let base = env::var("LOCALAPPDATA").unwrap_or_else(|_| {
            home_dir()
                .join("AppData")
                .join("Local")
                .to_string_lossy()
                .into_owned()
        });
        return PathBuf::from(base).join(APP_NAME);
    }
    if cfg!(target_os = "macos") {
        return home_dir()
            .join("Library")
            .join("Application Support")
            .join(APP_NAME);
    }
    if let Ok(xdg) = env::var("XDG_DATA_HOME") {
        return PathBuf::from(xdg).join(APP_NAME);
    }
    home_dir().join(".local").join("share").join(APP_NAME)
}

fn discover_model(explicit: Option<&str>, default_name: &str, ext: &str) -> Result<PathBuf, String> {
    if let Some(p) = explicit {
        return Ok(PathBuf::from(p));
    }
    let models_dir = data_root().join("models");
    let default_path = models_dir.join(default_name);
    if default_path.is_file() {
        return Ok(default_path);
    }
    let entries = fs::read_dir(&models_dir)
        .map_err(|_| format!("no models directory at {} — run the installer (see README)", models_dir.display()))?;
    let mut candidates: Vec<PathBuf> = entries
        .filter_map(|e| e.ok())
        .map(|e| e.path())
        .filter(|p| p.extension().map_or(false, |x| x == ext))
        .collect();
    candidates.sort();
    candidates
        .into_iter()
        .next()
        .ok_or_else(|| format!("no *.{} model found under {}", ext, models_dir.display()))
}

// ── language resolution (v10: one language per transcription) ─────────

/// Resolve `--language` to the single language v10 Transcription requires.
/// A single code is validated against the model; "auto" and comma-separated
/// subsets are resolved with the tinylid model.
fn resolve_language(language: &str, audio: &[f32], models_langs: &[&str]) -> Result<String, String> {
    if language.eq_ignore_ascii_case("auto") || language.is_empty() {
        // auto: pick the best among all model languages.
        return detect_language(audio, models_langs, models_langs);
    }
    if language.contains(',') {
        // subset: validate each code, then pick the best among them.
        let mut picked: Vec<String> = Vec::new();
        for code in language.split(',') {
            let code = code.trim();
            if code.is_empty() {
                continue;
            }
            if !models_langs.iter().any(|c| c.eq_ignore_ascii_case(code)) {
                return Err(format!(
                    "unsupported language '{}', supported: {:?} (or use --language auto)",
                    code, models_langs
                ));
            }
            picked.push(code.to_string());
        }
        if picked.is_empty() {
            return Err(format!("no language codes in '{}'", language));
        }
        let cand: Vec<&str> = picked.iter().map(|s| s.as_str()).collect();
        return detect_language(audio, &cand, models_langs);
    }
    // single code
    let code = language.trim();
    if !models_langs.iter().any(|c| c.eq_ignore_ascii_case(code)) {
        return Err(format!(
            "unsupported language '{}', supported: {:?} (or use --language auto)",
            code, models_langs
        ));
    }
    Ok(code.to_string())
}

/// Pick one language with the tinylid model. `candidates` restricts the
/// choice; falls back to the model's first language when no speech is heard.
fn detect_language(audio: &[f32], candidates: &[&str], models_langs: &[&str]) -> Result<String, String> {
    let lid_path = data_root().join("models").join("tinylid.bin");
    let lid_bytes = fs::read(&lid_path).map_err(|e| {
        format!(
            "cannot read tinylid model {}: {} — run the installer to update it",
            lid_path.display(),
            e
        )
    })?;
    let mut lid = tinyasr::lid::Model::from_bytes(&lid_bytes)
        .map_err(|e| format!("invalid tinylid model {}: {}", lid_path.display(), e))?;
    // VAD narrows detection to speech; optional (detection still works without).
    let vad_path = data_root().join("models").join(VAD_MODEL);
    if let Ok(vad) = fs::read(&vad_path) {
        let _ = lid.set_vad(&vad);
    }
    // Detection only needs the start of the recording.
    let window = tinyasr::lid::first_30s(audio, 16000);
    match lid.detect(window, candidates) {
        Some((lang, _prob)) => Ok(lang),
        None => {
            let fb = models_langs.first().copied().unwrap_or("en");
            eprintln!("warning: tinylid heard no speech; using '{}'", fb);
            Ok(fb.to_string())
        }
    }
}

// ── transcribe subcommand ────────────────────────────────────────────

fn run_transcribe(
    input_path: &str,
    output_path: &str,
    language: &str,
    asr_model_path: &str,
    vad_model_path: &str,
    ffmpeg_path: &str,
) -> Result<(), String> {
    // 1. Decode audio with ffmpeg to 16 kHz mono f32le PCM on stdout
    let mut child = Command::new(ffmpeg_path)
        .args(&[
            "-nostdin", "-v", "error",
            "-i", input_path,
            "-ac", "1", "-ar", "16000",
            "-f", "f32le", "-acodec", "pcm_f32le",
            "pipe:1",
        ])
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| format!("cannot start ffmpeg ({}): {}", ffmpeg_path, e))?;

    let mut stdout = child.stdout.take().ok_or("no stdout pipe")?;
    let mut stderr = child.stderr.take().ok_or("no stderr pipe")?;

    // Read all PCM bytes
    let mut pcm_buf = Vec::new();
    io::Read::by_ref(&mut stdout)
        .read_to_end(&mut pcm_buf)
        .map_err(|e| format!("ffmpeg read failed: {}", e))?;

    let ffmpeg_status = child.wait().map_err(|e| format!("ffmpeg wait failed: {}", e))?;
    let stderr_output: Vec<u8> = io::Read::by_ref(&mut stderr)
        .bytes()
        .collect::<Result<_, _>>()
        .map_err(|e| format!("stderr read failed: {}", e))?;

    if !ffmpeg_status.success() {
        let stderr_str = String::from_utf8_lossy(&stderr_output);
        return Err(format!("ffmpeg exited {}: {}", ffmpeg_status, stderr_str.trim()));
    }

    if pcm_buf.is_empty() {
        return Err("ffmpeg produced empty output".into());
    }

    if pcm_buf.len() % 4 != 0 {
        return Err(format!(
            "invalid PCM length: {} bytes (not multiple of 4)",
            pcm_buf.len()
        ));
    }

    let num_samples = pcm_buf.len() / 4;

    // 2. Parse f32le samples
    use std::slice;
    let f32_slice =
        unsafe { slice::from_raw_parts(pcm_buf.as_ptr() as *const f32, num_samples) };

    // Validate samples are finite
    for &s in f32_slice.iter().take(1024.min(num_samples)) {
        if !s.is_finite() {
            return Err("non-finite audio sample detected".into());
        }
    }

    // 3. Load models
    let asr_bytes = read_file_bytes(asr_model_path)?;
    let vad_bytes = read_file_bytes(vad_model_path)?;

    if asr_bytes.len() < 1024 {
        return Err("ASR model too small, likely corrupted".into());
    }
    if vad_bytes.len() < 1024 {
        return Err("VAD model too small, likely corrupted".into());
    }

    let (asr_data, vad_data) = (asr_bytes, vad_bytes);

    // 4. Transcribe (scoped so asr_data/vad_data live long enough)
    let transcript = {
        let models = Models::load(Files {
            asr: &asr_data,
            vad: &vad_data,
        })
        .map_err(|e| format!("failed to load models: {}", e))?;

        // v10 recognizes exactly ONE language per transcription. A single code
        // is used as-is; "auto" and comma-separated subsets are resolved up
        // front with tinylid (lid::Model::detect) to one model language.
        let lang = resolve_language(language, f32_slice, &models.langs())?;

        // Chunked full-context transcription (upstream file.rs API as of rev
        // 39021c53): one language, feed the audio, mark end-of-audio, then
        // drain decoded pieces via the iterator.
        let mut transcription = Transcription::new(&models, &lang, 4)
            .map_err(|e| format!("failed to start transcription: {}", e))?;
        transcription.push(f32_slice);
        transcription.finish();

        // Collect all words and join them
        let mut all_words: Vec<Word> = Vec::new();
        for piece in transcription.by_ref() {
            all_words.extend(piece);
        }

        // Join words: space before every word unless `join` says otherwise
        let mut text = String::new();
        for (i, word) in all_words.iter().enumerate() {
            if i > 0 && !word.join {
                text.push(' ');
            }
            text.push_str(&word.text);
        }

        text.trim().to_string()
    };

    // 5. Write output atomically
    let tmp_path = format!("{}.tmp", output_path);
    let mut out_file =
        File::create(&tmp_path).map_err(|e| format!("cannot create output file: {}", e))?;
    out_file
        .write_all(transcript.as_bytes())
        .map_err(|e| format!("write failed: {}", e))?;
    out_file.flush().map_err(|e| format!("flush failed: {}", e))?;
    drop(out_file);

    fs::rename(&tmp_path, output_path)
        .map_err(|e| format!("atomic rename failed: {}", e))?;

    Ok(())
}

// ── check subcommand ─────────────────────────────────────────────────

fn run_check(asr_model_path: &str, vad_model_path: &str) -> Result<(), String> {
    let asr_bytes = read_file_bytes(asr_model_path)?;
    let vad_bytes = read_file_bytes(vad_model_path)?;

    if asr_bytes.len() < 1024 {
        return Err("ASR model too small".into());
    }
    if vad_bytes.len() < 1024 {
        return Err("VAD model too small".into());
    }

    let (asr_data, vad_data) = (asr_bytes, vad_bytes);
    let models =
        Models::load(Files { asr: &asr_data, vad: &vad_data }).map_err(|e| e.to_string())?;

    let langs = models.langs();
    eprintln!("check: OK");
    eprintln!("  tinyasr ABI: {}", tinyasr::version());
    eprintln!("  supported languages: {:?}", langs);
    eprintln!("  ASR model: {} bytes", asr_data.len());
    eprintln!("  VAD model: {} bytes", vad_data.len());
    let lid_path = data_root().join("models").join("tinylid.bin");
    eprintln!("  tinylid model: {}", if lid_path.is_file() { "present" } else { "missing" });

    Ok(())
}

// ── main ─────────────────────────────────────────────────────────────

fn main() {
    let (cmd, args) = match parse_args() {
        Ok(v) => v,
        Err(e) => {
            eprintln!("error: {}", e);
            eprintln_args();
        }
    };

    let result = match cmd.as_str() {
        "transcribe" => {
            let input_path = match get_arg(&args, "input") {
                Some(v) => v,
                None => eprintln_args(),
            };
            let output_path = match get_arg(&args, "output") {
                Some(v) => v,
                None => eprintln_args(),
            };
            // Default: automatic language detection.
            let language = get_arg(&args, "language").unwrap_or("auto");

            let (asr_path, vad_path) = match (
                discover_model(get_arg(&args, "asr-model"), DEFAULT_ASR_MODEL, "tzf"),
                discover_model(get_arg(&args, "vad-model"), VAD_MODEL, "onnx"),
            ) {
                (Ok(a), Ok(v)) => (a, v),
                (Err(e), _) | (_, Err(e)) => {
                    eprintln!("error: {}", e);
                    std::process::exit(1);
                }
            };
            // ffmpeg: explicit --ffmpeg, else ffmpeg on PATH.
            let ffmpeg_path = get_arg(&args, "ffmpeg").unwrap_or("ffmpeg");

            run_transcribe(
                input_path,
                output_path,
                language,
                &asr_path.to_string_lossy(),
                &vad_path.to_string_lossy(),
                ffmpeg_path,
            )
        }
        "check" => {
            let asr_path = discover_model(get_arg(&args, "asr-model"), DEFAULT_ASR_MODEL, "tzf");
            let vad_path = discover_model(get_arg(&args, "vad-model"), VAD_MODEL, "onnx");
            let (asr_path, vad_path) = match (asr_path, vad_path) {
                (Ok(a), Ok(v)) => (a, v),
                (Err(e), _) | (_, Err(e)) => {
                    eprintln!("error: {}", e);
                    std::process::exit(1);
                }
            };
            run_check(
                &asr_path.to_string_lossy(),
                &vad_path.to_string_lossy(),
            )
        }
        _ => {
            eprintln!("unknown command: {}", cmd);
            eprintln_args();
        }
    };

    if let Err(e) = result {
        eprintln!("error: {}", e);
        std::process::exit(1);
    }
}