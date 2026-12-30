//! Trasporto HTTP del core: un trait (fake nei test) e l'implementazione con reqwest + rustls.

use std::future::Future;
use std::path::Path;
use std::pin::Pin;
use std::time::Duration;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Method {
    Get,
    Head,
    Post,
    Put,
    Delete,
    Options,
    Trace,
    Connect,
    Patch,
}

impl Method {
    /// Dalle costanti `HTTPClient.METHOD_*` di Godot.
    pub fn from_godot(m: i64) -> Method {
        match m {
            1 => Method::Head,
            2 => Method::Post,
            3 => Method::Put,
            4 => Method::Delete,
            5 => Method::Options,
            6 => Method::Trace,
            7 => Method::Connect,
            8 => Method::Patch,
            _ => Method::Get,
        }
    }

    pub fn as_str(&self) -> &'static str {
        match self {
            Method::Get => "GET",
            Method::Head => "HEAD",
            Method::Post => "POST",
            Method::Put => "PUT",
            Method::Delete => "DELETE",
            Method::Options => "OPTIONS",
            Method::Trace => "TRACE",
            Method::Connect => "CONNECT",
            Method::Patch => "PATCH",
        }
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct HttpRequest {
    pub method: Method,
    pub url: String,
    pub headers: Vec<(String, String)>,
    pub body: Option<Vec<u8>>,
}

impl HttpRequest {
    /// Valore di un'intestazione (nome case-insensitive).
    pub fn header(&self, name: &str) -> Option<&str> {
        self.headers.iter().find(|(k, _)| k.eq_ignore_ascii_case(name)).map(|(_, v)| v.as_str())
    }
}

#[derive(Debug, Clone, PartialEq)]
pub struct HttpResponse {
    pub status: u16,
    pub headers: Vec<(String, String)>,
    pub body: Vec<u8>,
}

impl HttpResponse {
    pub fn header(&self, name: &str) -> Option<&str> {
        self.headers.iter().find(|(k, _)| k.eq_ignore_ascii_case(name)).map(|(_, v)| v.as_str())
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum NetError {
    Network,
}

pub type SendFuture<'a> = Pin<Box<dyn Future<Output = Result<HttpResponse, NetError>> + Send + 'a>>;
pub type DownloadFuture<'a> = Pin<Box<dyn Future<Output = Result<u16, NetError>> + Send + 'a>>;

pub trait Transport: Send + Sync {
    fn send(&self, req: HttpRequest) -> SendFuture<'_>;

    /// Scarica il corpo della risposta in `dest` (solo con stato 200) e restituisce lo stato.
    /// Il default passa da `send` (corpo in memoria, va bene per i fake); `ReqwestTransport`
    /// scrive a pezzi senza tenere il corpo in memoria.
    fn download<'a>(&'a self, req: HttpRequest, dest: &'a Path) -> DownloadFuture<'a> {
        Box::pin(async move {
            let resp = self.send(req).await?;
            if resp.status == 200 {
                std::fs::write(dest, &resp.body).map_err(|_| NetError::Network)?;
            }
            Ok(resp.status)
        })
    }
}

/// reqwest con rustls: niente redirect seguiti e niente cookie store (i cookie li gestisce
/// `CookieJar`), come l'`HTTPClient` di Godot usato prima.
pub struct ReqwestTransport {
    client: reqwest::Client,
}

impl Default for ReqwestTransport {
    fn default() -> Self {
        let client = reqwest::Client::builder()
            .redirect(reqwest::redirect::Policy::none())
            .connect_timeout(Duration::from_secs(30))
            .build()
            .expect("client reqwest");
        ReqwestTransport { client }
    }
}

impl Transport for ReqwestTransport {
    fn send(&self, req: HttpRequest) -> SendFuture<'_> {
        Box::pin(async move {
            let method = reqwest::Method::from_bytes(req.method.as_str().as_bytes()).map_err(|_| NetError::Network)?;
            let mut b = self.client.request(method, &req.url);
            for (k, v) in &req.headers {
                b = b.header(k, v);
            }
            if let Some(body) = req.body {
                b = b.body(body);
            }
            let resp = b.send().await.map_err(|_| NetError::Network)?;
            let status = resp.status().as_u16();
            let headers = resp
                .headers()
                .iter()
                .map(|(k, v)| (k.as_str().to_string(), String::from_utf8_lossy(v.as_bytes()).into_owned()))
                .collect();
            let body = resp.bytes().await.map_err(|_| NetError::Network)?.to_vec();
            Ok(HttpResponse { status, headers, body })
        })
    }

    fn download<'a>(&'a self, req: HttpRequest, dest: &'a Path) -> DownloadFuture<'a> {
        Box::pin(async move {
            use std::io::Write;
            let mut b = self.client.get(&req.url);
            for (k, v) in &req.headers {
                b = b.header(k, v);
            }
            let mut resp = b.send().await.map_err(|_| NetError::Network)?;
            let status = resp.status().as_u16();
            if status != 200 {
                return Ok(status);
            }
            let mut f = std::io::BufWriter::new(std::fs::File::create(dest).map_err(|_| NetError::Network)?);
            // Niente timeout totale (il file è grande): si rinuncia se un pezzo tarda più di 60 s.
            while let Some(chunk) = tokio::time::timeout(Duration::from_secs(60), resp.chunk())
                .await
                .map_err(|_| NetError::Network)?
                .map_err(|_| NetError::Network)?
            {
                f.write_all(&chunk).map_err(|_| NetError::Network)?;
            }
            f.flush().map_err(|_| NetError::Network)?;
            Ok(status)
        })
    }
}
