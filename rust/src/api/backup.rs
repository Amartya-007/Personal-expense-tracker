use std::collections::HashSet;
use std::fs::{self, File, OpenOptions};
use std::io::{self, BufReader, BufWriter, Read, Write};
use std::panic::{AssertUnwindSafe, catch_unwind};
use std::path::Path;

use serde_json::Value;
use sha2::{Digest, Sha256};
use zip::ZipArchive;

const MANIFEST_NAME: &str = "manifest.json";
const DATABASE_NAME: &str = "mykhata.db";
const MAX_MANIFEST_BYTES: u64 = 1024 * 1024;
const COPY_BUFFER_BYTES: usize = 128 * 1024;

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum BackupErrorCode {
    BackupFileMissing,
    BackupFileEmpty,
    InvalidArchive,
    UnsafePath,
    DuplicateEntry,
    MissingRequiredFiles,
    InvalidManifest,
    ChecksumMismatch,
    IoError,
    UnexpectedPanic,
}

#[derive(Clone, Debug)]
pub struct BackupValidationResult {
    pub is_valid: bool,
    pub error_code: Option<BackupErrorCode>,
    pub message: String,
    pub extracted_files: i32,
    pub validated_bytes: i64,
}

impl BackupValidationResult {
    fn success(extracted_files: i32, validated_bytes: i64) -> Self {
        Self {
            is_valid: true,
            error_code: None,
            message: String::new(),
            extracted_files,
            validated_bytes,
        }
    }

    fn failure(code: BackupErrorCode, message: impl Into<String>) -> Self {
        Self {
            is_valid: false,
            error_code: Some(code),
            message: message.into(),
            extracted_files: 0,
            validated_bytes: 0,
        }
    }
}

struct EntryPlan {
    index: usize,
    output_name: Option<String>,
    should_extract: bool,
}

/// Reads every ZIP entry with bounded buffers, extracts only MyKhata files,
/// and verifies the manifest's database SHA-256 before Dart considers restore.
pub fn validate_and_extract_backup(
    archive_path: String,
    destination_path: String,
    include_receipts: bool,
) -> BackupValidationResult {
    match catch_unwind(AssertUnwindSafe(|| {
        validate_and_extract(
            Path::new(&archive_path),
            Path::new(&destination_path),
            include_receipts,
        )
    })) {
        Ok(Ok(result)) => result,
        Ok(Err(result)) => result,
        Err(_) => BackupValidationResult::failure(
            BackupErrorCode::UnexpectedPanic,
            "The backup could not be safely processed.",
        ),
    }
}

fn validate_and_extract(
    archive_path: &Path,
    destination: &Path,
    include_receipts: bool,
) -> Result<BackupValidationResult, BackupValidationResult> {
    let metadata = fs::metadata(archive_path).map_err(|_| {
        BackupValidationResult::failure(
            BackupErrorCode::BackupFileMissing,
            "The backup file could not be read.",
        )
    })?;
    if metadata.len() == 0 {
        return Err(BackupValidationResult::failure(
            BackupErrorCode::BackupFileEmpty,
            "The backup file is empty.",
        ));
    }

    let file = File::open(archive_path).map_err(io_failure)?;
    let mut archive = ZipArchive::new(file).map_err(|_| {
        BackupValidationResult::failure(
            BackupErrorCode::InvalidArchive,
            "The file is not a valid MyKhata backup (it may be damaged).",
        )
    })?;

    let plans = plan_entries(&mut archive, include_receipts)?;
    fs::create_dir_all(destination).map_err(io_failure)?;

    let mut extracted_files = 0_i32;
    let mut validated_bytes = 0_i64;
    for plan in plans {
        if !plan.should_extract {
            continue;
        }
        let mut entry = archive.by_index(plan.index).map_err(|_| {
            BackupValidationResult::failure(
                BackupErrorCode::InvalidArchive,
                "The file is not a valid MyKhata backup (it may be damaged).",
            )
        })?;

        let mut sink: Box<dyn Write> = if plan.should_extract {
            let name = plan.output_name.as_deref().ok_or_else(|| {
                BackupValidationResult::failure(
                    BackupErrorCode::InvalidArchive,
                    "The backup contains an invalid file entry.",
                )
            })?;
            let target = destination.join(name);
            if !target.starts_with(destination) {
                return Err(BackupValidationResult::failure(
                    BackupErrorCode::UnsafePath,
                    "The backup contains an unsafe file path and was not restored.",
                ));
            }
            let parent = target.parent().ok_or_else(|| {
                BackupValidationResult::failure(
                    BackupErrorCode::UnsafePath,
                    "The backup contains an unsafe file path and was not restored.",
                )
            })?;
            fs::create_dir_all(parent).map_err(io_failure)?;
            let output = OpenOptions::new()
                .write(true)
                .create_new(true)
                .open(&target)
                .map_err(io_failure)?;
            extracted_files += 1;
            Box::new(BufWriter::with_capacity(COPY_BUFFER_BYTES, output))
        } else {
            Box::new(io::sink())
        };

        let bytes = io::copy(&mut entry, &mut sink).map_err(|_| {
            BackupValidationResult::failure(
                BackupErrorCode::InvalidArchive,
                "The file is not a valid MyKhata backup (it may be damaged).",
            )
        })?;
        sink.flush().map_err(io_failure)?;
        validated_bytes = validated_bytes.saturating_add(bytes.min(i64::MAX as u64) as i64);
    }

    let manifest_path = destination.join(MANIFEST_NAME);
    let database_path = destination.join(DATABASE_NAME);
    if !manifest_path.is_file() || !database_path.is_file() {
        return Err(BackupValidationResult::failure(
            BackupErrorCode::MissingRequiredFiles,
            "The backup is missing its manifest or database.",
        ));
    }

    validate_manifest(&manifest_path, &database_path)?;
    Ok(BackupValidationResult::success(
        extracted_files,
        validated_bytes,
    ))
}

fn plan_entries(
    archive: &mut ZipArchive<File>,
    include_receipts: bool,
) -> Result<Vec<EntryPlan>, BackupValidationResult> {
    let mut plans = Vec::with_capacity(archive.len());
    let mut output_names = HashSet::new();

    for index in 0..archive.len() {
        let entry = archive.by_index(index).map_err(|_| {
            BackupValidationResult::failure(
                BackupErrorCode::InvalidArchive,
                "The file is not a valid MyKhata backup (it may be damaged).",
            )
        })?;
        if entry.is_dir() {
            continue;
        }

        let raw_name = entry.name().map_err(|_| {
            BackupValidationResult::failure(
                BackupErrorCode::InvalidArchive,
                "The file is not a valid MyKhata backup (it may be damaged).",
            )
        })?;
        let name = safe_entry_name(raw_name.as_ref())?;
        let should_extract = name.as_deref().is_some_and(|name| {
            name == MANIFEST_NAME
                || name == DATABASE_NAME
                || (include_receipts && name.starts_with("receipts/"))
        });
        if should_extract {
            let Some(output_name) = name.as_ref() else {
                return Err(BackupValidationResult::failure(
                    BackupErrorCode::InvalidArchive,
                    "The backup contains an invalid file entry.",
                ));
            };
            if !output_names.insert(output_name.clone()) {
                return Err(BackupValidationResult::failure(
                    BackupErrorCode::DuplicateEntry,
                    "The backup contains duplicate required file paths.",
                ));
            }
        }

        plans.push(EntryPlan {
            index,
            output_name: name,
            should_extract,
        });
    }
    Ok(plans)
}

fn safe_entry_name(raw: &str) -> Result<Option<String>, BackupValidationResult> {
    let name = raw.replace('\\', "/");
    let bytes = name.as_bytes();
    let has_drive_prefix = bytes.len() >= 2 && bytes[0].is_ascii_alphabetic() && bytes[1] == b':';
    if name.starts_with('/') || has_drive_prefix || name.split('/').any(|part| part == "..") {
        return Err(BackupValidationResult::failure(
            BackupErrorCode::UnsafePath,
            "The backup contains an unsafe file path and was not restored.",
        ));
    }

    let normalized = name
        .split('/')
        .filter(|part| !part.is_empty() && *part != ".")
        .collect::<Vec<_>>()
        .join("/");
    if normalized == MANIFEST_NAME || normalized == DATABASE_NAME {
        return Ok(Some(normalized));
    }
    if normalized.starts_with("receipts/") && normalized.len() > "receipts/".len() {
        return Ok(Some(normalized));
    }
    Ok(None)
}

fn validate_manifest(
    manifest_path: &Path,
    database_path: &Path,
) -> Result<(), BackupValidationResult> {
    let size = fs::metadata(manifest_path).map_err(io_failure)?.len();
    if size > MAX_MANIFEST_BYTES {
        return Err(BackupValidationResult::failure(
            BackupErrorCode::InvalidManifest,
            "The backup manifest is unreadable.",
        ));
    }

    let manifest: Value = serde_json::from_reader(BufReader::new(
        File::open(manifest_path).map_err(io_failure)?,
    ))
    .map_err(|_| {
        BackupValidationResult::failure(
            BackupErrorCode::InvalidManifest,
            "The backup manifest is unreadable.",
        )
    })?;
    let object = manifest.as_object().ok_or_else(|| {
        BackupValidationResult::failure(
            BackupErrorCode::InvalidManifest,
            "The backup manifest is unreadable.",
        )
    })?;

    let has_version = match object.get("version") {
        Some(Value::String(version)) => !version.is_empty(),
        Some(Value::Null) | None => false,
        Some(_) => true,
    };
    if !has_version {
        return Err(BackupValidationResult::failure(
            BackupErrorCode::InvalidManifest,
            "The backup manifest has no version.",
        ));
    }
    if object.get("appName").and_then(Value::as_str) != Some("MyKhata") {
        return Err(BackupValidationResult::failure(
            BackupErrorCode::InvalidManifest,
            "This is not a MyKhata backup.",
        ));
    }

    let expected = object.get("dbChecksum").and_then(Value::as_str);
    let Some(expected) = expected.filter(|checksum| !checksum.is_empty()) else {
        return Err(BackupValidationResult::failure(
            BackupErrorCode::InvalidManifest,
            "The backup is incomplete or corrupted: it has no integrity checksum.",
        ));
    };

    let actual = sha256_file(database_path).map_err(io_failure)?;
    if !actual.eq_ignore_ascii_case(expected) {
        return Err(BackupValidationResult::failure(
            BackupErrorCode::ChecksumMismatch,
            "The backup is incomplete or corrupted: its database failed the integrity check.",
        ));
    }
    Ok(())
}

fn sha256_file(path: &Path) -> io::Result<String> {
    let mut reader = BufReader::with_capacity(COPY_BUFFER_BYTES, File::open(path)?);
    let mut hasher = Sha256::new();
    let mut buffer = [0_u8; COPY_BUFFER_BYTES];
    loop {
        let count = reader.read(&mut buffer)?;
        if count == 0 {
            break;
        }
        hasher.update(&buffer[..count]);
    }
    Ok(hex_digest(hasher.finalize().as_ref()))
}

fn hex_digest(bytes: &[u8]) -> String {
    const HEX: &[u8; 16] = b"0123456789abcdef";
    let mut encoded = String::with_capacity(bytes.len() * 2);
    for byte in bytes {
        encoded.push(HEX[(byte >> 4) as usize] as char);
        encoded.push(HEX[(byte & 0x0f) as usize] as char);
    }
    encoded
}

fn io_failure(_: io::Error) -> BackupValidationResult {
    BackupValidationResult::failure(
        BackupErrorCode::IoError,
        "The backup could not be safely processed.",
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::PathBuf;
    use zip::write::SimpleFileOptions;
    use zip::{CompressionMethod, ZipWriter};

    fn fixture_archive(entries: &[(&str, &[u8])], destination: &Path) -> PathBuf {
        let path = destination.join("fixture.zip");
        let file = File::create(&path).unwrap();
        let mut writer = ZipWriter::new(file);
        let options = SimpleFileOptions::default().compression_method(CompressionMethod::Deflated);
        for (name, contents) in entries {
            writer.start_file(*name, options).unwrap();
            writer.write_all(contents).unwrap();
        }
        writer.finish().unwrap();
        path
    }

    fn manifest(database: &[u8], checksum_override: Option<&str>) -> Vec<u8> {
        let checksum = checksum_override
            .map(str::to_owned)
            .unwrap_or_else(|| hex_digest(Sha256::digest(database).as_ref()));
        format!(r#"{{"version":1,"appName":"MyKhata","dbChecksum":"{checksum}"}}"#).into_bytes()
    }

    fn temp_dir(label: &str) -> PathBuf {
        let dir = std::env::temp_dir().join(format!(
            "mykhata_rust_{label}_{}_{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn extracts_and_verifies_a_valid_backup() {
        let dir = temp_dir("valid");
        let database = b"sqlite backup bytes";
        let manifest = manifest(database, None);
        let archive = fixture_archive(
            &[
                (MANIFEST_NAME, &manifest),
                (DATABASE_NAME, database),
                ("receipts/2026/receipt.jpg", b"receipt"),
                ("ignored.txt", b"ignored but crc-checked"),
            ],
            &dir,
        );

        let result = validate_and_extract_backup(
            archive.to_string_lossy().into_owned(),
            dir.join("output").to_string_lossy().into_owned(),
            false,
        );

        assert!(result.is_valid, "{}", result.message);
        assert!(dir.join("output").join(MANIFEST_NAME).is_file());
        assert!(dir.join("output").join(DATABASE_NAME).is_file());
        assert!(!dir.join("output/receipts/2026/receipt.jpg").exists());
        assert!(result.validated_bytes >= (manifest.len() + database.len()) as i64);

        let restore_result = validate_and_extract_backup(
            archive.to_string_lossy().into_owned(),
            dir.join("restore_output").to_string_lossy().into_owned(),
            true,
        );
        assert!(restore_result.is_valid, "{}", restore_result.message);
        assert!(
            dir.join("restore_output/receipts/2026/receipt.jpg")
                .is_file()
        );
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn rejects_checksum_mismatch() {
        let dir = temp_dir("checksum");
        let database = b"sqlite backup bytes";
        let manifest = manifest(database, Some("00"));
        let archive = fixture_archive(
            &[(MANIFEST_NAME, &manifest), (DATABASE_NAME, database)],
            &dir,
        );

        let result = validate_and_extract_backup(
            archive.to_string_lossy().into_owned(),
            dir.join("output").to_string_lossy().into_owned(),
            true,
        );

        assert_eq!(result.error_code, Some(BackupErrorCode::ChecksumMismatch));
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn rejects_unsafe_paths_before_writing_them() {
        let dir = temp_dir("traversal");
        let archive = fixture_archive(&[("../../outside.txt", b"bad")], &dir);

        let result = validate_and_extract_backup(
            archive.to_string_lossy().into_owned(),
            dir.join("output").to_string_lossy().into_owned(),
            true,
        );

        assert_eq!(result.error_code, Some(BackupErrorCode::UnsafePath));
        assert!(!dir.join("outside.txt").exists());
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn rejects_incomplete_archives() {
        let dir = temp_dir("incomplete");
        let archive = fixture_archive(&[(MANIFEST_NAME, br#"{"version":1}"#)], &dir);

        let result = validate_and_extract_backup(
            archive.to_string_lossy().into_owned(),
            dir.join("output").to_string_lossy().into_owned(),
            true,
        );

        assert_eq!(
            result.error_code,
            Some(BackupErrorCode::MissingRequiredFiles)
        );
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn rejects_unreadable_manifest() {
        let dir = temp_dir("manifest");
        let database = b"sqlite backup bytes";
        let archive = fixture_archive(
            &[(MANIFEST_NAME, b"not json"), (DATABASE_NAME, database)],
            &dir,
        );

        let result = validate_and_extract_backup(
            archive.to_string_lossy().into_owned(),
            dir.join("output").to_string_lossy().into_owned(),
            true,
        );

        assert_eq!(result.error_code, Some(BackupErrorCode::InvalidManifest));
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn reports_corrupt_receipt_crc_when_receipts_are_requested() {
        let dir = temp_dir("receipt_crc");
        let database = b"sqlite backup bytes";
        let manifest = manifest(database, None);
        let marker = b"receipt-payload-marker";
        let archive = dir.join("fixture.zip");
        let file = File::create(&archive).unwrap();
        let mut writer = ZipWriter::new(file);
        writer
            .start_file(MANIFEST_NAME, SimpleFileOptions::default())
            .unwrap();
        writer.write_all(&manifest).unwrap();
        writer
            .start_file(DATABASE_NAME, SimpleFileOptions::default())
            .unwrap();
        writer.write_all(database).unwrap();
        writer
            .start_file(
                "receipts/receipt.bin",
                SimpleFileOptions::default().compression_method(CompressionMethod::Stored),
            )
            .unwrap();
        writer.write_all(marker).unwrap();
        writer.finish().unwrap();
        let mut bytes = fs::read(&archive).unwrap();
        let index = bytes
            .windows(marker.len())
            .position(|candidate| candidate == marker)
            .unwrap();
        bytes[index] ^= 0x01;
        fs::write(&archive, bytes).unwrap();

        let result = validate_and_extract_backup(
            archive.to_string_lossy().into_owned(),
            dir.join("output").to_string_lossy().into_owned(),
            true,
        );

        assert_eq!(result.error_code, Some(BackupErrorCode::InvalidArchive));
        fs::remove_dir_all(dir).unwrap();
    }

    #[test]
    fn streams_large_entry_without_changing_its_contents() {
        let dir = temp_dir("large");
        let database = vec![b'x'; 16 * 1024 * 1024];
        let manifest = manifest(&database, None);
        let archive_path = dir.join("large.zip");
        let file = File::create(&archive_path).unwrap();
        let mut writer = ZipWriter::new(file);
        writer
            .start_file(MANIFEST_NAME, SimpleFileOptions::default())
            .unwrap();
        writer.write_all(&manifest).unwrap();
        writer
            .start_file(
                DATABASE_NAME,
                SimpleFileOptions::default().compression_method(CompressionMethod::Deflated),
            )
            .unwrap();
        let chunk = [b'x'; 64 * 1024];
        for _ in 0..database.len() / chunk.len() {
            writer.write_all(&chunk).unwrap();
        }
        writer.finish().unwrap();

        let result = validate_and_extract_backup(
            archive_path.to_string_lossy().into_owned(),
            dir.join("output").to_string_lossy().into_owned(),
            false,
        );

        assert!(result.is_valid, "{}", result.message);
        assert_eq!(
            fs::metadata(dir.join("output").join(DATABASE_NAME))
                .unwrap()
                .len(),
            16 * 1024 * 1024
        );
        fs::remove_dir_all(dir).unwrap();
    }
}
