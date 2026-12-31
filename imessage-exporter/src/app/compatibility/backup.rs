use std::{
    env::temp_dir,
    fs::File,
    io::{BufRead, BufWriter, IsTerminal, Write, copy, stdin},
    path::{Path, PathBuf},
};

use crabapple::{
    Authentication, Backup, backup::models::manifest::manifest_plist::ManifestData,
    error::BackupError,
};
use imessage_database::{tables::table::DEFAULT_PATH_IOS, util::platform::Platform};

use crate::app::{
    contacts,
    error::RuntimeError,
    options::{OPTION_CLEARTEXT_PASSWORD, Options},
};

const MAX_IN_MEMORY_DECRYPT: u64 = 25 * 1024 * 1024;

/// Open the iOS backup, prompting for a password if it is encrypted and one was not provided.
///
/// Returns `Ok(None)` for non-iOS platforms or for unencrypted iOS backups.
pub fn decrypt_backup(options: &Options) -> Result<Option<Backup>, RuntimeError> {
    if !matches!(options.platform, Platform::iOS) {
        return Ok(None);
    }

    // Reading Manifest.plist is cheap and tells us whether the backup is encrypted
    // without needing to derive any keys.
    let manifest_data = ManifestData::from_plist(options.db_path.join("Manifest.plist"))?;

    if !manifest_data.is_encrypted {
        if options.cleartext_password.is_some() {
            return Err(RuntimeError::InvalidOptions(format!(
                "--{OPTION_CLEARTEXT_PASSWORD} was provided, but the iOS backup at {} is not encrypted.",
                options.db_path.display()
            )));
        }
        return Ok(None);
    }

    let password = match options.cleartext_password.as_deref() {
        Some(pw) => pw.to_string(),
        None => prompt_for_password()?,
    };

    eprintln!("Decrypting iOS backup...");
    eprintln!("  [1/5] Deriving backup keys...");
    let backup = match Backup::open(options.db_path.clone(), &Authentication::Password(password)) {
        Ok(backup) => backup,
        Err(BackupError::PasswordOrKeyIncorrect) => {
            return Err(RuntimeError::InvalidOptions(
                "The iOS backup password was incorrect.".to_string(),
            ));
        }
        Err(other) => return Err(other.into()),
    };

    Ok(Some(backup))
}

/// Read the backup password from one line of non-terminal input.
///
/// Returns `None` when the input is empty, so an unattended run still fails with a clear error.
fn read_piped_password(mut input: impl BufRead) -> std::io::Result<Option<String>> {
    let mut line = String::new();
    input.read_line(&mut line)?;
    // Strip only the line ending: a password can begin or end with spaces.
    let password = line.strip_suffix('\n').unwrap_or(&line);
    let password = password.strip_suffix('\r').unwrap_or(password);
    Ok((!password.is_empty()).then(|| password.to_string()))
}

/// Get the backup password from piped standard input, or prompt on the controlling terminal.
fn prompt_for_password() -> Result<String, RuntimeError> {
    if !stdin().is_terminal() {
        return read_piped_password(stdin().lock())?.ok_or_else(|| {
            RuntimeError::InvalidOptions(format!(
                "No terminal available to prompt for the iOS backup password; pipe it to standard input or pass --{OPTION_CLEARTEXT_PASSWORD} for non-interactive use."
            ))
        });
    }
    eprintln!("Encrypted iOS backup detected. Enter password (input hidden):");
    rpassword::prompt_password("> ").map_err(|e| {
        RuntimeError::InvalidOptions(format!(
            "Unable to read password interactively ({e}); pass --{OPTION_CLEARTEXT_PASSWORD} for non-interactive use."
        ))
    })
}

/// Write the decrypted Messages database from the iOS backup to a temp file.
///
/// The real name is `Library/SMS/sms.db`
pub fn get_decrypted_message_database(backup: &Backup) -> Result<PathBuf, RuntimeError> {
    let (_, file_id) = DEFAULT_PATH_IOS.split_at(3);
    eprintln!("  [2/5] Resolving messages database...");
    let file = backup.get_file(file_id)?;
    let mut decrypted_chat_db = backup.decrypt_entry_stream(&file)?;

    // Write decrypted sms.db into a platform-specific temporary directory
    let tmp_path = temp_dir().join("crabapple-sms.db");
    let mut file = File::create(&tmp_path)?;

    // Stream-decrypt directly into the temp file
    eprintln!("  [3/5] Decrypting messages database...");
    copy(&mut decrypted_chat_db, &mut file)?;
    Ok(tmp_path)
}

/// Write the decrypted Contacts database from the iOS backup to a temp file.
///
/// The real name is `Library/AddressBook/AddressBook.sqlitedb`
pub fn get_decrypted_contacts_database(backup: &Backup) -> Result<PathBuf, RuntimeError> {
    let (_, file_id) = contacts::DEFAULT_PATH_IOS.split_at(3);
    eprintln!("  [4/5] Resolving contacts database...");
    let file = backup.get_file(file_id)?;
    let mut decrypted_contacts_db = backup.decrypt_entry_stream(&file)?;

    // Write decrypted contacts.db into a platform-specific temporary directory
    let tmp_path = temp_dir().join("crabapple-contacts.db");
    let mut file = File::create(&tmp_path)?;

    // Stream-decrypt directly into the temp file
    eprintln!("  [5/5] Decrypting contacts database...");
    copy(&mut decrypted_contacts_db, &mut file)?;

    Ok(tmp_path)
}

/// Decrypt one iOS backup file into a temporary file.
pub fn decrypt_file(backup: &Backup, from: &Path) -> Result<PathBuf, RuntimeError> {
    match backup.get_file(
        from.file_name()
            .ok_or_else(|| RuntimeError::FileNameError {
                path: from.to_path_buf(),
                reason: "path has no file name component",
            })?
            .to_str()
            .ok_or_else(|| RuntimeError::FileNameError {
                path: from.to_path_buf(),
                reason: "file name is not valid UTF-8",
            })?,
    ) {
        Ok(file) => {
            let temp_dir = temp_dir().join(&file.file_id);
            let mut temp_file = File::create(&temp_dir)?;

            // Get the size of the file
            let file_size = file.metadata.size;
            // Stream larger files to avoid holding them in memory.
            if file_size > MAX_IN_MEMORY_DECRYPT {
                // Copy via disk
                let mut decryption_stream = backup.decrypt_entry_stream(&file)?;
                let mut writer = BufWriter::new(temp_file);

                // Copy all data from reader to writer
                copy(&mut decryption_stream, &mut writer)?;

                // Ensure all buffered data is flushed to disk
                writer.flush()?;
            } else {
                // Copy via memory
                let decrypted_bytes = backup.decrypt_entry(&file)?;
                temp_file.write_all(&decrypted_bytes)?;
            }

            // Ensure we remove the temporary file later
            Ok(temp_dir)
        }
        Err(why) => Err(why.into()),
    }
}

#[cfg(test)]
mod tests {
    use super::read_piped_password;

    #[test]
    fn piped_password_keeps_spaces_and_drops_line_ending() {
        let read = |input: &str| read_piped_password(input.as_bytes()).unwrap();
        assert_eq!(read(" pass word \n").as_deref(), Some(" pass word "));
        assert_eq!(read("secret\r\nignored\n").as_deref(), Some("secret"));
        assert_eq!(read("secret").as_deref(), Some("secret"));
    }

    #[test]
    fn empty_piped_password_is_none() {
        assert_eq!(read_piped_password(&b""[..]).unwrap(), None);
        assert_eq!(read_piped_password(&b"\n"[..]).unwrap(), None);
    }
}
