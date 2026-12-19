//! Local JSON-lines bridge for the Windows/Linux command bar. The UI never posts
//! input itself. The same client validates the brain, capture scope and actions.
use crate::disclosure;
use crate::media::{self, MediaKind};
use crate::protocol::{ConfirmReply, InputNack, NackScope, SessionCreated, ev};
use crate::session::Client;
use crate::transport::Transport;
use serde::Deserialize;
use serde_json::json;
use std::io::{self, BufRead};
use std::sync::mpsc::{TryRecvError, sync_channel};
use std::time::{Duration, Instant};

#[derive(Deserialize)]
#[serde(tag = "op", rename_all = "snake_case", deny_unknown_fields)]
enum Request {
    AllowDrive,
    Accept {
        instructions: String,
        gap_ms: u64,
    },
    Text {
        text: String,
    },
    Live {
        provider: String,
        responsive: bool,
        speak: bool,
    },
    Listen {
        mode: String,
        phrase: String,
    },
    FinishSpeech,
    MuteLive {
        muted: bool,
    },
    EndLive,
    Audio {
        samples: Vec<i16>,
    },
    Confirm {
        id: String,
        approved: bool,
    },
    Stop,
}

fn read() -> Result<Request, String> {
    let mut line = String::new();
    if io::stdin().lock().read_line(&mut line).map_err(|e| e.to_string())? == 0 {
        return Err("desktop closed".into());
    }
    serde_json::from_str(&line).map_err(|_| "invalid desktop command".into())
}

pub fn drive_consent(output: &mut impl FnMut(String)) -> Result<(), String> {
    output(json!({"type":"drive_consent"}).to_string());
    if !matches!(read()?, Request::AllowDrive) {
        return Err("Drive was not authorized".into());
    }
    Ok(())
}

pub fn run<T: Transport>(
    client: &mut Client<T>,
    created: &SessionCreated,
    mut output: impl FnMut(String),
) -> Result<(), String> {
    let details = disclosure::line(created, &disclosure::env_base_url);
    output(json!({"type":"disclosure","details":details,"mode":client.cfg.mode.as_str()}).to_string());
    let Request::Accept { instructions, gap_ms } = read()? else {
        return Err("screen sharing was not authorized".into());
    };
    if instructions.chars().count() > 2000 {
        return Err("custom instructions too long".into());
    }
    client.action_gap = Duration::from_millis(gap_ms.min(1000));
    client.send(ev::MEMORY_SET, &json!({"text":"","instructions":instructions}))?;
    if !client.capture_once()? {
        return Err("Screen unavailable. Check capture permissions or the selected window.".into());
    }
    output(json!({"type":"ready"}).to_string());
    let (tx, rx) = sync_channel(8);
    std::thread::spawn(move || {
        while let Ok(request) = read() {
            if tx.send(request).is_err() {
                break;
            }
        }
    });
    let mut last_frame = Instant::now();
    let mut seq: u32 = 0;
    let mut live = false;
    let mut recording: Option<String> = None;
    let mut spoken_replies = false;
    loop {
        client.poll_user()?;
        if client.stopped() {
            break;
        }
        match rx.try_recv() {
            Err(TryRecvError::Disconnected) | Ok(Request::Stop) => {
                let released = client.release_input();
                client.send(
                    ev::INPUT_NACK,
                    &InputNack {
                        scope: NackScope::Escape,
                        cmd_ids: vec![],
                        released,
                    },
                )?;
                break;
            }
            Err(TryRecvError::Empty) => (),
            Ok(Request::Text { text }) if !text.trim().is_empty() => {
                client.send(ev::INPUT_TEXT_APPEND, &json!({"text": text, "steer":true}))?
            }
            Ok(Request::Listen { mode, phrase })
                if !live
                    && recording.is_none()
                    && matches!(mode.as_str(), "push_to_talk" | "wake_phrase" | "open_mic")
                    && !phrase.trim().is_empty()
                    && phrase.chars().count() <= 128 =>
            {
                client.send(ev::SESSION_CONFIG, &json!({"listen_mode":mode,"wake_phrase":phrase}))?;
                recording = Some(mode);
            }
            Ok(Request::FinishSpeech) if recording.is_some() => {
                if recording.take().as_deref() == Some("push_to_talk") {
                    client.send(ev::INPUT_AUDIO_END, &json!({}))?;
                } else {
                    client.send(ev::SESSION_CONFIG, &json!({"listen_mode":"push_to_talk"}))?;
                }
            }
            Ok(Request::Live {
                provider,
                responsive,
                speak,
            }) if !live && recording.is_none() && !provider.is_empty() => {
                spoken_replies = speak;
                client.send(
                    ev::LIVE_START,
                    &json!({"provider":provider,"responsive":responsive,"speak":speak}),
                )?;
            }
            Ok(Request::MuteLive { muted }) => {
                if live {
                    client.send(ev::SESSION_CONFIG, &json!({"live_muted":muted}))?;
                }
            }
            Ok(Request::EndLive) => {
                live = false;
                client.send(ev::LIVE_STOP, &json!({}))?;
            }
            Ok(Request::Audio { samples }) => {
                if (live || recording.is_some()) && !samples.is_empty() && samples.len() <= 4800 {
                    let bytes: Vec<_> = samples.into_iter().flat_map(i16::to_le_bytes).collect();
                    seq = seq.wrapping_add(1);
                    client
                        .t
                        .send_binary(media::encode(MediaKind::AudioIn, client.now(), seq, &bytes))?;
                }
            }
            Ok(Request::Confirm { id, approved }) => {
                if let Some((pending, deadline)) = &client.pending_confirmation
                    && pending == &id
                {
                    let allowed = approved && Instant::now() < *deadline;
                    client.pending_confirmation = None;
                    client.send(
                        ev::CONFIRM_REPLY,
                        &ConfirmReply {
                            confirm_id: id,
                            approved: allowed,
                        },
                    )?;
                }
            }
            _ => return Err("unexpected desktop command".into()),
        }
        client.pump(Duration::from_millis(12))?;
        if std::mem::take(&mut client.interrupted) {
            output(json!({"type":"takeover"}).to_string());
        }
        if let Some(bytes) = client.voice.take()
            && spoken_replies
            && live
        {
            let samples: Vec<i16> = bytes
                .chunks_exact(2)
                .map(|pair| i16::from_le_bytes([pair[0], pair[1]]))
                .collect();
            output(json!({"type":"voice","data":{"samples":samples}}).to_string());
        }
        for mark in client.annotations.drain(..) {
            output(mark.to_string());
        }
        if let Some(event) = client.update.take() {
            if event.kind == ev::LIVE_STATE {
                live = event.data["on"] == true;
            }
            output(json!({"type":event.kind,"data":event.data}).to_string());
        }
        if client.stopped() {
            break;
        }
        if last_frame.elapsed() >= Duration::from_millis(if live { 200 } else { 400 }) {
            client.capture_once()?;
            last_frame = Instant::now();
            client.results.clear();
            client.log.clear();
            client.said.clear();
            client.labels.clear();
        }
    }
    output(json!({"type":"stopped"}).to_string());
    Ok(())
}
