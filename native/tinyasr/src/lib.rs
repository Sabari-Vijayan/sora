use std::ffi::{CStr, CString, c_char};
use std::fmt::Write as _;
use std::ptr;
use tinyasr::{Models, Transcription, Word};

pub struct Engine {
    models: Models,
}

fn write_error(message: &str, output: *mut u8, capacity: usize) {
    if output.is_null() || capacity == 0 {
        return;
    }
    let bytes = message.as_bytes();
    let count = bytes.len().min(capacity - 1);
    // SAFETY: output points to a writable caller-owned buffer of `capacity` bytes.
    unsafe {
        ptr::copy_nonoverlapping(bytes.as_ptr(), output, count);
        *output.add(count) = 0;
    }
}

unsafe fn read_string<'a>(value: *const c_char) -> Result<&'a str, &'static str> {
    if value.is_null() {
        return Err("Missing string argument.");
    }
    // SAFETY: the caller provides a NUL-terminated UTF-8 C string.
    unsafe { CStr::from_ptr(value) }
        .to_str()
        .map_err(|_| "String argument is not valid UTF-8.")
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn capture_asr_load(
    asr_path: *const c_char,
    vad_path: *const c_char,
    error: *mut u8,
    error_capacity: usize,
) -> *mut Engine {
    let result = (|| {
        // SAFETY: paths are C strings owned by the Dart caller for this call.
        let asr_path = unsafe { read_string(asr_path) }?;
        // SAFETY: paths are C strings owned by the Dart caller for this call.
        let vad_path = unsafe { read_string(vad_path) }?;
        let models = Models::load_file(asr_path, vad_path)
        .map_err(|_| "TinyASR could not load its model files.")?;
        Ok::<_, &'static str>(Box::into_raw(Box::new(Engine { models })))
    })();

    match result {
        Ok(engine) => engine,
        Err(message) => {
            write_error(message, error, error_capacity);
            ptr::null_mut()
        }
    }
}

fn escape_json(value: &str, output: &mut String) {
    output.push('"');
    for character in value.chars() {
        match character {
            '"' => output.push_str("\\\""),
            '\\' => output.push_str("\\\\"),
            '\n' => output.push_str("\\n"),
            '\r' => output.push_str("\\r"),
            '\t' => output.push_str("\\t"),
            character if character < ' ' => {
                let _ = write!(output, "\\u{:04x}", character as u32);
            }
            character => output.push(character),
        }
    }
    output.push('"');
}

fn words_json(words: &[Word]) -> String {
    let mut output = String::from("[");
    for (index, word) in words.iter().enumerate() {
        if index > 0 {
            output.push(',');
        }
        output.push_str("{\"text\":");
        escape_json(&word.text, &mut output);
        let _ = write!(
            output,
            ",\"start\":{},\"end\":{},\"join\":{}}}",
            word.start,
            word.end,
            word.join
        );
    }
    output.push(']');
    output
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn capture_asr_transcribe(
    engine: *mut Engine,
    samples: *const f32,
    sample_count: usize,
    language: *const c_char,
    beam: u32,
    error: *mut u8,
    error_capacity: usize,
) -> *mut c_char {
    if engine.is_null() || samples.is_null() || sample_count == 0 {
        write_error("ASR engine and non-empty audio are required.", error, error_capacity);
        return ptr::null_mut();
    }

    let result = (|| {
        // SAFETY: `engine` is created by capture_asr_load and remains live for this call.
        let engine = unsafe { &mut *engine };
        // SAFETY: `samples` points to `sample_count` readable f32 samples for this call.
        let samples = unsafe { std::slice::from_raw_parts(samples, sample_count) };
        // SAFETY: language is a NUL-terminated string owned by the caller for this call.
        let language = unsafe { read_string(language) }?;
        let mut transcription =
            Transcription::new(&engine.models, language, beam.max(1) as usize)
                .map_err(|_| "TinyASR does not support the selected language.")?;
        transcription.push(samples);
        transcription.finish();
        let words: Vec<Word> = transcription.flatten().collect();
        Ok::<_, &'static str>(words_json(&words))
    })();

    match result {
        Ok(json) => match CString::new(json) {
            Ok(json) => json.into_raw(),
            Err(_) => {
                write_error("TinyASR returned text containing a NUL byte.", error, error_capacity);
                ptr::null_mut()
            }
        },
        Err(message) => {
            write_error(message, error, error_capacity);
            ptr::null_mut()
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn capture_asr_free_result(result: *mut c_char) {
    if !result.is_null() {
        // SAFETY: result was returned by CString::into_raw in capture_asr_transcribe.
        drop(unsafe { CString::from_raw(result) });
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn capture_asr_close(engine: *mut Engine) {
    if !engine.is_null() {
        // SAFETY: engine was returned by Box::into_raw in capture_asr_load.
        drop(unsafe { Box::from_raw(engine) });
    }
}
