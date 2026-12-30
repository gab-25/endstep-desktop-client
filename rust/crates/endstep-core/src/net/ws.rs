//! Una connessione WebSocket (tokio-tungstenite, rustls) che riporta apertura, testi e chiusura
//! come eventi e riceve testi da mandare e la richiesta di chiusura come comandi.

use futures_util::{SinkExt, StreamExt};
use tokio::sync::mpsc::UnboundedReceiver;
use tokio_tungstenite::tungstenite::Message;
use tokio_tungstenite::tungstenite::client::IntoClientRequest;
use tokio_tungstenite::tungstenite::http::HeaderValue;
use tokio_tungstenite::tungstenite::protocol::CloseFrame;
use tokio_tungstenite::tungstenite::protocol::frame::coding::CloseCode;

#[derive(Debug, Clone, PartialEq)]
pub enum WsEvent {
    Open,
    Text(String),
    /// Codice e motivo di chiusura; 1006 se la connessione cade o non si apre.
    Closed { code: i64, reason: String },
}

#[derive(Debug, Clone, PartialEq)]
pub enum WsCommand {
    Send(String),
    Close,
}

/// Apre `url` con `headers` e resta in ascolto finché la connessione o il comando `Close` la
/// chiudono. Dopo `Closed` non arrivano altri eventi.
pub async fn run_peer(
    url: String,
    headers: Vec<(String, String)>,
    mut commands: UnboundedReceiver<WsCommand>,
    events: impl Fn(WsEvent) + Send + 'static,
) {
    let Ok(mut req) = url.as_str().into_client_request() else {
        events(WsEvent::Closed { code: 1006, reason: String::new() });
        return;
    };
    for (k, v) in &headers {
        if let (Ok(name), Ok(val)) =
            (k.parse::<tokio_tungstenite::tungstenite::http::HeaderName>(), HeaderValue::from_str(v))
        {
            req.headers_mut().insert(name, val);
        }
    }
    let Ok((stream, _)) = tokio_tungstenite::connect_async(req).await else {
        events(WsEvent::Closed { code: 1006, reason: String::new() });
        return;
    };
    events(WsEvent::Open);
    let (mut write, mut read) = stream.split();
    loop {
        tokio::select! {
            cmd = commands.recv() => match cmd {
                Some(WsCommand::Send(text)) => {
                    if write.send(Message::Text(text)).await.is_err() {
                        events(WsEvent::Closed { code: 1006, reason: String::new() });
                        return;
                    }
                }
                Some(WsCommand::Close) | None => {
                    let _ = write.send(Message::Close(Some(CloseFrame { code: CloseCode::Normal, reason: "".into() }))).await;
                    return;
                }
            },
            msg = read.next() => match msg {
                Some(Ok(Message::Text(t))) => events(WsEvent::Text(t)),
                Some(Ok(Message::Binary(b))) => events(WsEvent::Text(String::from_utf8_lossy(&b).into_owned())),
                Some(Ok(Message::Close(frame))) => {
                    let (code, reason) = frame
                        .map(|f| (i64::from(u16::from(f.code)), f.reason.to_string()))
                        .unwrap_or((1005, String::new()));
                    events(WsEvent::Closed { code, reason });
                    return;
                }
                Some(Ok(_)) => {}
                Some(Err(_)) | None => {
                    events(WsEvent::Closed { code: 1006, reason: String::new() });
                    return;
                }
            },
        }
    }
}
