# Spreadsheets

- `ExcelToCSV`: `.xlsx`, `.xlsm`, `.xlsb`, `.xls` and `.ods`, read by the owner's LibreOffice (as in `OfficeToPDF`). One sheet gives one file; several give a folder with
  a file for each. Empty sheets are left out. Numbers keep all their digits, formulas give their results, and dates look as they do in the sheet.
  Files with accents start with the invisible mark (BOM) that Excel needs to show them right.
- `CSVToExcel`: `.csv` and `.tsv`, written here without LibreOffice, because that would turn "007" into 7. Real numbers, percentages and year-month-day dates;
  everything else stays text, also anything that looks like a formula. The first line is bold and stays in view if it looks like headings.
  Works out commas, semicolons or tabs, and reads 3,14 as a number only in files with semicolons.

Known limits: dates such as 3/4/2026 stay text, because day and month can't be told apart. Numbers with thousands separators or currency signs stay text.
Formatting, charts and formulas can't be kept in CSV. Workbooks with a password are refused.

Open source used: LibreOffice, installed by the owner; not shipped with the app.
