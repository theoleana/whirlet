# Spreadsheets

- `ExcelToCSV`: `.xlsx` and `.xlsm`, read here. `OldExcelToCSV`: `.xlsb`, `.xls` and `.ods`, by LibreOffice (as in `OfficeToPDF`). Both write the same. One sheet gives one
  file; several give a folder with a file for each. Empty sheets are left out, hidden ones aren't. Numbers have up to 15 digits, as in Excel; formulas give the results
  saved in the file; dates are day, month and year as this Mac's region writes them, or year-month-day if the sheet does.
- Workbooks are untrusted: `ZipArchive` checks every place and stops at a limit, whatever size a part claims, and XML with a DOCTYPE is refused.
  Files with accents start with the invisible mark (BOM) that Excel needs to show them right.
- `CSVToExcel`: `.csv` and `.tsv`, written here without LibreOffice, because that would turn "007" into 7. Real numbers, percentages and year-month-day dates;
  everything else stays text, also anything that looks like a formula. The first line is bold and stays in view if it looks like headings.
  Works out commas, semicolons or tabs, and reads 3,14 as a number only in files with semicolons.

Known limits: a formula without a saved result, from a program that never calculated it, stays empty. Dates such as 3/4/2026 stay text, because day and month can't be told apart. Numbers with thousands separators or currency signs stay text.
Formatting, charts and formulas can't be kept in CSV. Workbooks with a password are refused.

Open source used: LibreOffice, the owner's or downloaded by the app; not shipped with it. zlib, part of macOS.
