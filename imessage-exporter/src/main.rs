#![forbid(unsafe_code)]
#![doc = include_str!("../README.md")]
mod app;
mod exporters;

pub use exporters::{html::HTML, txt::TXT};

use std::{
    io::{stdin, stdout},
    path::Path,
    process::ExitCode,
};

use app::{
    contacts::ContactsIndex,
    options::{OPTION_CUSTOM_CONTACTS_DB_PATH, OPTION_LOOKUP_CONTACTS, Options, from_command_line},
    runtime::Config,
};

fn main() -> ExitCode {
    // Get args from command line
    let args = from_command_line();

    // Looking up contact names needs no messages and exports nothing
    if args.get_flag(OPTION_LOOKUP_CONTACTS) {
        let path: Option<&String> = args.get_one(OPTION_CUSTOM_CONTACTS_DB_PATH);
        let found = ContactsIndex::build(path.map(Path::new))
            .map_err(|why| why.to_string())
            .and_then(|index| {
                index
                    .write_lookup(stdin().lock(), stdout().lock())
                    .map_err(|why| why.to_string())
            });
        return match found {
            Ok(()) => ExitCode::SUCCESS,
            Err(why) => {
                eprintln!("Unable to read contacts: {why}");
                ExitCode::FAILURE
            }
        };
    }

    // Create application options
    let options = Options::from_args(&args);

    // Create app state and start
    match options {
        Ok(options) => match Config::new(options) {
            Ok(mut app) => {
                // Resolve the filtered contacts, if provided
                app.resolve_filtered_handles();

                if let Err(why) = app.start() {
                    eprintln!("Unable to export: {why}");
                    return ExitCode::FAILURE;
                }
                ExitCode::SUCCESS
            }
            Err(why) => {
                eprintln!("Invalid configuration: {why}");
                ExitCode::FAILURE
            }
        },
        Err(why) => {
            eprintln!("Invalid command line options: {why}");
            ExitCode::FAILURE
        }
    }
}
