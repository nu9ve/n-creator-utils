//! nu9ve-link-v1 §2: TLS 1.3 only, both sides presenting their Ed25519 device key as a raw public key
//! (RFC 7250), with ring as the only crypto provider. The server takes only paired keys, read from
//! `paired.json` at every handshake; the client takes only the key it paired for the device it dials.

use rustls::DigitallySignedStruct;
use rustls::SignatureScheme;
use rustls::client::danger::{HandshakeSignatureValid, ServerCertVerified, ServerCertVerifier};
use rustls::crypto::{CryptoProvider, WebPkiSupportedAlgorithms, ring};
use rustls::pki_types::{
    CertificateDer, PrivateKeyDer, PrivatePkcs8KeyDer, ServerName, SubjectPublicKeyInfoDer,
    UnixTime,
};
use rustls::server::danger::{ClientCertVerified, ClientCertVerifier};
use rustls::sign::CertifiedKey;
use rustls::{ClientConfig, DistinguishedName, ServerConfig};
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::Arc;

/// The name the client gives TLS. Raw public keys carry no names; this one is never looked up.
pub(super) const SERVER_NAME: &str = "nu9ve-link.invalid";

fn provider() -> Arc<CryptoProvider> {
    Arc::new(ring::default_provider())
}

fn algorithms() -> WebPkiSupportedAlgorithms {
    ring::default_provider().signature_verification_algorithms
}

/// The device key as rustls signs with it: PKCS#8 v1 for Ed25519 (RFC 8410), and its raw public key.
fn certified(secret: &[u8; 32], public: &[u8; 32]) -> Result<Arc<CertifiedKey>, rustls::Error> {
    let mut pkcs8 = vec![
        0x30, 0x2e, 0x02, 0x01, 0x00, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x70, 0x04, 0x22, 0x04,
        0x20,
    ];
    pkcs8.extend_from_slice(secret);
    let key = ring::default_provider()
        .key_provider
        .load_private_key(PrivateKeyDer::Pkcs8(PrivatePkcs8KeyDer::from(pkcs8)))?;
    Ok(Arc::new(CertifiedKey::new(
        vec![CertificateDer::from(nu9ve_link::spki(public))],
        key,
    )))
}

fn refuse(message: &str) -> rustls::Error {
    rustls::Error::General(format!("nu9ve-link: {message}"))
}

fn tls13_only(
    message: &[u8],
    cert: &CertificateDer<'_>,
    dss: &DigitallySignedStruct,
) -> Result<HandshakeSignatureValid, rustls::Error> {
    rustls::crypto::verify_tls13_signature_with_raw_key(
        message,
        &SubjectPublicKeyInfoDer::from(cert.as_ref()),
        dss,
        &algorithms(),
    )
}

/// The paired devices and their keys, as `paired.json` says now.
pub(super) fn paired(dir: &Path) -> HashMap<String, [u8; 32]> {
    super::super::read_json(&dir.join("paired.json"))
        .ok()
        .flatten()
        .and_then(|v| {
            v.as_object().map(|m| {
                m.iter()
                    .filter_map(|(k, v)| {
                        Some((k.clone(), nu9ve_exchange::decode_public(v.as_str()?)?))
                    })
                    .collect()
            })
        })
        .unwrap_or_default()
}

/// The paired device with this raw public key, if any.
pub(super) fn device_of(dir: &Path, der: &[u8]) -> Option<String> {
    let key = nu9ve_link::key_of_spki(der)?;
    paired(dir)
        .into_iter()
        .find(|(_, k)| *k == key)
        .map(|(id, _)| id)
}

#[derive(Debug)]
struct PeerIsPaired {
    dir: PathBuf,
}

impl ClientCertVerifier for PeerIsPaired {
    fn root_hint_subjects(&self) -> &[DistinguishedName] {
        &[]
    }

    fn verify_client_cert(
        &self,
        end_entity: &CertificateDer<'_>,
        intermediates: &[CertificateDer<'_>],
        _now: UnixTime,
    ) -> Result<ClientCertVerified, rustls::Error> {
        if !intermediates.is_empty() || device_of(&self.dir, end_entity.as_ref()).is_none() {
            return Err(refuse("the client is not a paired device"));
        }
        Ok(ClientCertVerified::assertion())
    }

    fn verify_tls12_signature(
        &self,
        _: &[u8],
        _: &CertificateDer<'_>,
        _: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        Err(refuse("TLS 1.3 only"))
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        tls13_only(message, cert, dss)
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        vec![SignatureScheme::ED25519]
    }

    fn requires_raw_public_keys(&self) -> bool {
        true
    }
}

#[derive(Debug)]
struct ServerIs {
    expected: [u8; 32],
}

impl ServerCertVerifier for ServerIs {
    fn verify_server_cert(
        &self,
        end_entity: &CertificateDer<'_>,
        intermediates: &[CertificateDer<'_>],
        _: &ServerName<'_>,
        _: &[u8],
        _: UnixTime,
    ) -> Result<ServerCertVerified, rustls::Error> {
        if !intermediates.is_empty()
            || nu9ve_link::key_of_spki(end_entity.as_ref()) != Some(self.expected)
        {
            return Err(refuse("the server is not the paired device it should be"));
        }
        Ok(ServerCertVerified::assertion())
    }

    fn verify_tls12_signature(
        &self,
        _: &[u8],
        _: &CertificateDer<'_>,
        _: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        Err(refuse("TLS 1.3 only"))
    }

    fn verify_tls13_signature(
        &self,
        message: &[u8],
        cert: &CertificateDer<'_>,
        dss: &DigitallySignedStruct,
    ) -> Result<HandshakeSignatureValid, rustls::Error> {
        tls13_only(message, cert, dss)
    }

    fn supported_verify_schemes(&self) -> Vec<SignatureScheme> {
        vec![SignatureScheme::ED25519]
    }

    fn requires_raw_public_keys(&self) -> bool {
        true
    }
}

pub(super) fn server(
    dir: &Path,
    secret: &[u8; 32],
    public: &[u8; 32],
) -> Result<Arc<ServerConfig>, rustls::Error> {
    let config = ServerConfig::builder_with_provider(provider())
        .with_protocol_versions(&[&rustls::version::TLS13])?
        .with_client_cert_verifier(Arc::new(PeerIsPaired {
            dir: dir.to_path_buf(),
        }))
        .with_cert_resolver(Arc::new(
            rustls::server::AlwaysResolvesServerRawPublicKeys::new(certified(secret, public)?),
        ));
    Ok(Arc::new(config))
}

pub(super) fn client(
    secret: &[u8; 32],
    public: &[u8; 32],
    expected: [u8; 32],
) -> Result<Arc<ClientConfig>, rustls::Error> {
    let config = ClientConfig::builder_with_provider(provider())
        .with_protocol_versions(&[&rustls::version::TLS13])?
        .dangerous()
        .with_custom_certificate_verifier(Arc::new(ServerIs { expected }))
        .with_client_cert_resolver(Arc::new(
            rustls::client::AlwaysResolvesClientRawPublicKeys::new(certified(secret, public)?),
        ));
    Ok(Arc::new(config))
}
