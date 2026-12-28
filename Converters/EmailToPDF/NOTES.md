# EmailToPDF

Saved emails: `.eml`, `.emlx` (Apple Mail) and `.msg` (Outlook). Subject, sender, recipients and date go on top, then the email as sent.
The readers for all three are written here, without open source libraries.

- **Private:** nothing is loaded from the internet and no scripts run, so the sender doesn't learn that the email was opened.
  Pictures that are only on the internet are replaced by their description, and the result says so. `testNothingIsLoadedOrRun` checks this with a server on this Mac.
- Pictures inside the email are shown where they belong. Other attached pictures come at the end. Other attachments are only listed, with their size.
- Outlook files use the web page, else the one wrapped in rich text (`\fromhtml1`), else the plain text.
- Tried by hand on Apache POI's public sample messages (`test-data/hsmf`), which aren't in the repository.

Known limits: real rich text emails from Outlook (not web pages) lose their formatting. Signed and encrypted emails aren't opened. Emails attached to an email are only listed.
Times are shown in this Mac's time zone.

Open source used: none.
