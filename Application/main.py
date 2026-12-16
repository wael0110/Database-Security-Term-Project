"""SRMS - Secure Student Records Management System GUI (Member 5)
Requires: pip install pyodbc and Microsoft ODBC Driver 17/18 for SQL Server.
Database operations are performed only through the existing SRMS stored procedures/views.
"""
import tkinter as tk
from tkinter import ttk, messagebox
import pyodbc
import os, json, base64, sys
from pathlib import Path

SERVER = r"DESKTOP-5TJRK0C"
DATABASE = "SRMS"
ROLES = ("Instructor", "TA", "Student", "Guest")
CLEARANCE = {"Instructor": 2, "TA": 2, "Student": 1, "Guest": 0}

# Palette
BG = "#F3F6FB"
NAV = "#14243A"
NAV_ACTIVE = "#243D5B"
PRIMARY = "#2563EB"
TEXT = "#17263C"
MUTED = "#718096"
WHITE = "#FFFFFF"
BORDER = "#E3EAF3"
DARK = False
SETTINGS_FILE = Path(os.environ.get("APPDATA", str(Path.home()))) / "SRMS" / "settings.json"

def load_settings():
    try:
        return json.loads(SETTINGS_FILE.read_text(encoding="utf-8"))
    except Exception:
        return {}

def save_settings(data):
    try:
        SETTINGS_FILE.parent.mkdir(parents=True, exist_ok=True)
        SETTINGS_FILE.write_text(json.dumps(data, ensure_ascii=False, indent=2), encoding="utf-8")
    except Exception:
        pass

def protect_password(password):
    """Encrypt a remembered password with Windows DPAPI (bound to this Windows user)."""
    if os.name != "nt":
        return None
    import ctypes
    from ctypes import wintypes
    class DATA_BLOB(ctypes.Structure):
        _fields_ = [("cbData", wintypes.DWORD), ("pbData", ctypes.POINTER(ctypes.c_ubyte))]
    raw = password.encode("utf-8")
    buf = (ctypes.c_ubyte * len(raw)).from_buffer_copy(raw)
    inp = DATA_BLOB(len(raw), ctypes.cast(buf, ctypes.POINTER(ctypes.c_ubyte)))
    out = DATA_BLOB()
    if not ctypes.windll.crypt32.CryptProtectData(ctypes.byref(inp), "SRMS saved login", None, None, None, 0, ctypes.byref(out)):
        raise OSError("Windows could not encrypt the saved password.")
    try:
        return base64.b64encode(ctypes.string_at(out.pbData, out.cbData)).decode("ascii")
    finally:
        ctypes.windll.kernel32.LocalFree(out.pbData)

def unprotect_password(encoded):
    if os.name != "nt" or not encoded:
        return ""
    import ctypes
    from ctypes import wintypes
    class DATA_BLOB(ctypes.Structure):
        _fields_ = [("cbData", wintypes.DWORD), ("pbData", ctypes.POINTER(ctypes.c_ubyte))]
    raw = base64.b64decode(encoded)
    buf = (ctypes.c_ubyte * len(raw)).from_buffer_copy(raw)
    inp = DATA_BLOB(len(raw), ctypes.cast(buf, ctypes.POINTER(ctypes.c_ubyte)))
    out = DATA_BLOB()
    if not ctypes.windll.crypt32.CryptUnprotectData(ctypes.byref(inp), None, None, None, None, 0, ctypes.byref(out)):
        return ""
    try:
        return ctypes.string_at(out.pbData, out.cbData).decode("utf-8")
    finally:
        ctypes.windll.kernel32.LocalFree(out.pbData)

def palette(dark=None):
    d = DARK if dark is None else dark
    return ({"BG":"#101827", "NAV":"#0B1422", "NAV_ACTIVE":"#233B59", "PRIMARY":"#4F8CFF", "TEXT":"#E8EEF8", "MUTED":"#A7B4C7", "WHITE":"#182438", "BORDER":"#2B3A50"} if d else
            {"BG":"#F3F6FB", "NAV":"#14243A", "NAV_ACTIVE":"#243D5B", "PRIMARY":"#2563EB", "TEXT":"#17263C", "MUTED":"#718096", "WHITE":"#FFFFFF", "BORDER":"#E3EAF3"})


def connect(username, password):
    drivers = pyodbc.drivers()
    driver = next((d for d in ("ODBC Driver 18 for SQL Server", "ODBC Driver 17 for SQL Server", "SQL Server") if d in drivers), None)
    if not driver:
        raise RuntimeError("Install Microsoft ODBC Driver 17 or 18 for SQL Server.")
    q = lambda x: "{" + str(x).replace("}", "}}") + "}"
    conn = pyodbc.connect(
        f"DRIVER={q(driver)};SERVER={q(SERVER)};DATABASE={q(DATABASE)};"
        f"UID={q(username)};PWD={q(password)};TrustServerCertificate=yes",
        autocommit=True,
    )
    user = conn.cursor().execute("EXEC dbo.usp_sec_Login ?", password).fetchone()
    if user is None:
        conn.close()
        raise RuntimeError("Login failed or account is inactive.")
    return conn, user


def fetch_rows(conn, sql, *params):
    cur = conn.cursor().execute(sql, *params)
    # SQL Server procedures can emit intermediate row-count/result tokens.
    # Skip result sets without columns and stop at the first tabular result.
    while cur.description is None:
        if not cur.nextset():
            return [], []
    columns = [d[0] for d in cur.description]
    rows = cur.fetchall()
    return columns, rows


def execute(conn, sql, *params):
    conn.cursor().execute(sql, *params)


def apply_palette_globals():
    """Keep legacy Tk widget color constants synchronized with the active theme."""
    global BG, NAV, NAV_ACTIVE, PRIMARY, TEXT, MUTED, WHITE, BORDER
    c = palette()
    BG, NAV, NAV_ACTIVE = c["BG"], c["NAV"], c["NAV_ACTIVE"]
    PRIMARY, TEXT, MUTED = c["PRIMARY"], c["TEXT"], c["MUTED"]
    WHITE, BORDER = c["WHITE"], c["BORDER"]


def setup_style(root):
    c = palette()
    style = ttk.Style(root)
    try:
        style.theme_use("clam")
    except tk.TclError:
        pass
    style.configure(".", font=("Segoe UI", 10))
    style.configure("TFrame", background=c["BG"])
    style.configure("Card.TFrame", background=c["WHITE"], relief="flat")
    style.configure("TLabel", background=c["BG"], foreground=c["TEXT"], font=("Segoe UI", 10))
    style.configure("Card.TLabel", background=c["WHITE"], foreground=c["TEXT"], font=("Segoe UI", 10))
    style.configure("Title.TLabel", font=("Segoe UI", 21, "bold"), foreground=c["TEXT"], background=c["BG"])
    style.configure("Sub.TLabel", font=("Segoe UI", 10), foreground=c["MUTED"], background=c["BG"])
    style.configure("TButton", font=("Segoe UI", 10, "bold"), padding=(13, 8), background=c["WHITE"], foreground=c["TEXT"])
    style.map("TButton", background=[("active", c["BORDER"])], foreground=[("disabled", c["MUTED"])])
    style.configure("Primary.TButton", background=c["PRIMARY"], foreground="#FFFFFF")
    style.map("Primary.TButton", background=[("active", c["PRIMARY"])], foreground=[("active", "#FFFFFF")])
    style.configure("TEntry", fieldbackground=c["WHITE"], foreground=c["TEXT"], insertcolor=c["TEXT"], bordercolor=c["BORDER"], padding=7)
    style.configure("TCombobox", fieldbackground=c["WHITE"], background=c["WHITE"], foreground=c["TEXT"], arrowcolor=c["TEXT"], padding=6)
    style.map("TCombobox", fieldbackground=[("readonly", c["WHITE"])], foreground=[("readonly", c["TEXT"])])
    style.configure("TCheckbutton", background=c["WHITE"], foreground=c["TEXT"])
    style.map("TCheckbutton", background=[("active", c["WHITE"])], foreground=[("active", c["TEXT"])])
    style.configure("TLabelframe", background=c["WHITE"], foreground=c["TEXT"], bordercolor=c["BORDER"])
    style.configure("TLabelframe.Label", background=c["WHITE"], foreground=c["TEXT"], font=("Segoe UI", 10, "bold"))
    style.configure("Treeview", background=c["WHITE"], fieldbackground=c["WHITE"], foreground=c["TEXT"], rowheight=36, bordercolor=c["BORDER"], borderwidth=1, font=("Segoe UI", 9))
    style.configure("Treeview.Heading", background=("#263B55" if DARK else "#E8EEF7"), foreground=("#F2F6FC" if DARK else "#17263C"), font=("Segoe UI", 9, "bold"), padding=10, relief="flat")
    style.map("Treeview", background=[("selected", "#345783" if DARK else "#DCEAFE")], foreground=[("selected", "#FFFFFF" if DARK else "#17263C")])
    style.configure("Vertical.TScrollbar", background=c["WHITE"], troughcolor=c["BG"], arrowcolor=c["TEXT"])
    style.configure("Horizontal.TScrollbar", background=c["WHITE"], troughcolor=c["BG"], arrowcolor=c["TEXT"])
    style.configure("TNotebook", background=c["BG"], borderwidth=0)


def recolor_tree(widget):
    """Recolor classic Tk widgets; ttk widgets are themed through setup_style()."""
    c = palette()
    bg_map = {
        "#14243A": c["NAV"], "#0B1422": c["NAV"], "#243D5B": c["NAV_ACTIVE"], "#233B59": c["NAV_ACTIVE"],
        "#FFFFFF": c["WHITE"], "white": c["WHITE"], "#182438": c["WHITE"],
        "#F3F6FB": c["BG"], "#101827": c["BG"], "#EAF1FF": ("#203A60" if DARK else "#EAF1FF"),
        "#EAF0F8": ("#263B55" if DARK else "#EAF0F8"),
    }
    fg_map = {
        "#17263C": c["TEXT"], "#E8EEF8": c["TEXT"], "#718096": c["MUTED"], "#A7B4C7": c["MUTED"],
        "#2563EB": c["PRIMARY"], "#4F8CFF": c["PRIMARY"], "#D5E0ED": "#D5E0ED", "#FFFFFF": "#FFFFFF",
    }
    try:
        cls = widget.winfo_class()
        if cls in ("Frame", "Label", "Button", "Checkbutton"):
            old_bg = str(widget.cget("bg"))
            old_fg = str(widget.cget("fg")) if "fg" in widget.keys() else c["TEXT"]
            new_bg = bg_map.get(old_bg, c["BG"])
            new_fg = fg_map.get(old_fg, c["TEXT"])
            if cls == "Button":
                is_nav = old_bg in ("#14243A", "#0B1422", "#243D5B", "#233B59")
                widget.configure(bg=new_bg, fg=new_fg, activebackground=c["NAV_ACTIVE"] if is_nav else c["BORDER"])
            else:
                widget.configure(bg=new_bg, fg=new_fg)
        elif cls in ("Entry", "Text", "Listbox"):
            widget.configure(bg=c["WHITE"], fg=c["TEXT"], insertbackground=c["TEXT"],
                             selectbackground=("#365A86" if DARK else "#CFE0FA"),
                             selectforeground="#FFFFFF" if DARK else c["TEXT"])
    except (tk.TclError, KeyError):
        pass
    for child in widget.winfo_children():
        recolor_tree(child)


class SecureTree(ttk.Treeview):
    """Read-only grid: copying/cutting/pasting records is disabled (Member 5 bonus)."""
    def __init__(self, parent, **kwargs):
        super().__init__(parent, **kwargs)
        for sequence in ("<Control-c>", "<Control-C>", "<Control-x>", "<Control-X>",
                         "<Control-v>", "<Control-V>", "<Control-Insert>", "<Shift-Insert>",
                         "<<Copy>>", "<<Cut>>", "<<Paste>>"):
            self.bind(sequence, self._deny_clipboard, add=True)
        self.bind("<Button-3>", self._deny_menu, add=True)
    @staticmethod
    def _deny_clipboard(_event):
        return "break"
    @staticmethod
    def _deny_menu(_event):
        return "break"


class DataPage(ttk.Frame):
    def __init__(self, parent, conn, title, sql, params=()):
        super().__init__(parent, padding=22)
        self.conn, self.sql, self.params = conn, sql, params
        ttk.Label(self, text=title, style="Title.TLabel").pack(anchor="w")
        ttk.Label(self, text="Authorized records are displayed according to your database role.", style="Sub.TLabel").pack(anchor="w", pady=(3, 16))
        card = ttk.Frame(self, style="Card.TFrame", padding=12)
        card.pack(fill="both", expand=True)
        top = ttk.Frame(card, style="Card.TFrame"); top.pack(fill="x", pady=(0, 10))
        ttk.Label(top, text="Records", background=WHITE, font=("Segoe UI", 11, "bold")).pack(side="left")
        ttk.Button(top, text="Refresh", command=self.refresh).pack(side="right")
        grid = ttk.Frame(card, style="Card.TFrame"); grid.pack(fill="both", expand=True)
        self.tree = SecureTree(grid, show="headings")
        sy = ttk.Scrollbar(grid, orient="vertical", command=self.tree.yview)
        sx = ttk.Scrollbar(grid, orient="horizontal", command=self.tree.xview)
        self.tree.configure(yscrollcommand=sy.set, xscrollcommand=sx.set)
        self.tree.grid(row=0, column=0, sticky="nsew"); sy.grid(row=0, column=1, sticky="ns"); sx.grid(row=1, column=0, sticky="ew")
        grid.rowconfigure(0, weight=1); grid.columnconfigure(0, weight=1)
        self.refresh()
    def refresh(self):
        try:
            cols, data = fetch_rows(self.conn, self.sql, *self.params)
            self.tree.delete(*self.tree.get_children())
            self.tree["columns"] = cols
            for col in cols:
                self.tree.heading(col, text=col)
                self.tree.column(col, width=max(115, min(240, len(col) * 12)), anchor="center", stretch=True)
            for row in data:
                self.tree.insert("", "end", values=list(row))
        except Exception as exc:
            messagebox.showerror("Database error", str(exc))


class GradesPage(ttk.Frame):
    """Grade entry/edit screen. SQL Server enforces Admin/Instructor and course scope."""
    def __init__(self, parent, conn):
        super().__init__(parent, padding=22)
        self.conn = conn
        self.rows_by_iid = {}
        ttk.Label(self, text="Grades", style="Title.TLabel").pack(anchor="w")
        ttk.Label(self, text="Add or update grades for authorized courses. Student access remains limited to published grades.", style="Sub.TLabel", wraplength=950).pack(anchor="w", pady=(3, 14))

        card = ttk.Frame(self, style="Card.TFrame", padding=14)
        card.pack(fill="both", expand=True)
        form = ttk.LabelFrame(card, text="Add / Update Grade", padding=12)
        form.pack(fill="x", pady=(0, 12))

        self.student_var = tk.StringVar()
        self.course_var = tk.StringVar()
        self.grade_var = tk.StringVar()
        self.published_var = tk.BooleanVar(value=False)

        fields = ttk.Frame(form, style="Card.TFrame")
        fields.pack(fill="x")
        for col in range(4): fields.columnconfigure(col, weight=1)
        ttk.Label(fields, text="Student ID", style="Card.TLabel").grid(row=0, column=0, sticky="w", padx=5)
        ttk.Label(fields, text="Course ID", style="Card.TLabel").grid(row=0, column=1, sticky="w", padx=5)
        ttk.Label(fields, text="Grade (0–100)", style="Card.TLabel").grid(row=0, column=2, sticky="w", padx=5)
        ttk.Entry(fields, textvariable=self.student_var).grid(row=1, column=0, sticky="ew", padx=5, pady=(4, 8))
        ttk.Entry(fields, textvariable=self.course_var).grid(row=1, column=1, sticky="ew", padx=5, pady=(4, 8))
        ttk.Entry(fields, textvariable=self.grade_var).grid(row=1, column=2, sticky="ew", padx=5, pady=(4, 8))
        ttk.Checkbutton(fields, text="Published (visible to student)", variable=self.published_var).grid(row=1, column=3, sticky="w", padx=8, pady=(4, 8))

        actions = ttk.Frame(form, style="Card.TFrame")
        actions.pack(fill="x", pady=(4, 0))
        ttk.Button(actions, text="Save Grade", style="Primary.TButton", command=self.save).pack(side="left")
        ttk.Button(actions, text="Clear Form", command=self.clear_form).pack(side="left", padx=8)
        ttk.Button(actions, text="Refresh", command=self.refresh).pack(side="right")

        grid = ttk.Frame(card, style="Card.TFrame")
        grid.pack(fill="both", expand=True)
        self.tree = SecureTree(grid, show="headings", selectmode="browse")
        sy = ttk.Scrollbar(grid, orient="vertical", command=self.tree.yview)
        sx = ttk.Scrollbar(grid, orient="horizontal", command=self.tree.xview)
        self.tree.configure(yscrollcommand=sy.set, xscrollcommand=sx.set)
        self.tree.grid(row=0, column=0, sticky="nsew"); sy.grid(row=0, column=1, sticky="ns"); sx.grid(row=1, column=0, sticky="ew")
        grid.rowconfigure(0, weight=1); grid.columnconfigure(0, weight=1)
        self.tree.bind("<<TreeviewSelect>>", self.load_selected)
        self.refresh()

    def refresh(self):
        try:
            cols, data = fetch_rows(self.conn, "EXEC dbo.usp_sec_GetGradeRecords")
            required = {"StudentID", "CourseID", "FullName", "CourseCode", "Grade", "IsPublished"}
            if not required.issubset(set(cols)):
                raise RuntimeError("Run Update_Grades_Management.sql first; the secure grade query is missing required columns.")
            self._last_cols = cols
            self.rows_by_iid.clear(); self.tree.delete(*self.tree.get_children())
            visible = ["StudentID", "FullName", "CourseID", "CourseCode", "Grade", "IsPublished"]
            self.tree["columns"] = visible
            for col in visible:
                self.tree.heading(col, text=col)
                self.tree.column(col, width=140 if col not in ("FullName", "CourseCode") else 190, anchor="center", stretch=True)
            for row in data:
                iid = self.tree.insert("", "end", values=[row[cols.index(c)] for c in visible])
                self.rows_by_iid[iid] = row
        except Exception as exc:
            messagebox.showerror("Grades load failed", str(exc))

    def load_selected(self, _event=None):
        selected = self.tree.selection()
        if not selected: return
        row = self.rows_by_iid.get(selected[0])
        if row is None: return
        self.student_var.set(str(row[self._last_cols.index("StudentID")]))
        self.course_var.set(str(row[self._last_cols.index("CourseID")]))
        self.grade_var.set(str(row[self._last_cols.index("Grade")]))
        self.published_var.set(bool(row[self._last_cols.index("IsPublished")]))

    def save(self):
        try:
            student_id = int(self.student_var.get().strip())
            course_id = int(self.course_var.get().strip())
            grade = float(self.grade_var.get().strip())
            if not 0 <= grade <= 100:
                raise ValueError("Grade must be between 0 and 100.")
            execute(self.conn, "EXEC dbo.usp_sec_SaveGrade ?, ?, ?, ?", student_id, course_id, grade, int(self.published_var.get()))
            messagebox.showinfo("Saved", "Grade saved successfully.")
            self.refresh(); self.clear_form()
        except ValueError as exc:
            messagebox.showwarning("Invalid input", str(exc) or "Enter numeric Student ID, Course ID and Grade.")
        except Exception as exc:
            messagebox.showerror("Save failed", str(exc))

    def clear_form(self):
        self.student_var.set(""); self.course_var.set(""); self.grade_var.set(""); self.published_var.set(False)
        for item in self.tree.selection(): self.tree.selection_remove(item)


class AttendancePage(ttk.Frame):
    """Instructor attendance editor; all writes go through the secured SQL procedure."""
    def __init__(self, parent, conn):
        super().__init__(parent, padding=22)
        self.conn = conn
        self.rows_by_iid = {}
        ttk.Label(self, text="Attendance", style="Title.TLabel").pack(anchor="w")
        ttk.Label(self, text="Select a record to change its status, or enter a new record. SQL Server checks your course permissions.", style="Sub.TLabel", wraplength=950).pack(anchor="w", pady=(3, 14))

        card = ttk.Frame(self, style="Card.TFrame", padding=14)
        card.pack(fill="both", expand=True)
        form = ttk.LabelFrame(card, text="Add / Update Attendance", padding=12)
        form.pack(fill="x", pady=(0, 12))

        self.student_var = tk.StringVar()
        self.course_var = tk.StringVar()
        self.date_var = tk.StringVar()
        self.status_var = tk.StringVar(value="Present")

        fields = ttk.Frame(form, style="Card.TFrame")
        fields.pack(fill="x")
        for col in range(4):
            fields.columnconfigure(col, weight=1)
        ttk.Label(fields, text="Student ID", style="Card.TLabel").grid(row=0, column=0, sticky="w", padx=5)
        ttk.Label(fields, text="Course ID", style="Card.TLabel").grid(row=0, column=1, sticky="w", padx=5)
        ttk.Label(fields, text="Session Date (YYYY-MM-DD)", style="Card.TLabel").grid(row=0, column=2, sticky="w", padx=5)
        ttk.Label(fields, text="Status", style="Card.TLabel").grid(row=0, column=3, sticky="w", padx=5)
        ttk.Entry(fields, textvariable=self.student_var).grid(row=1, column=0, sticky="ew", padx=5, pady=(4, 8))
        ttk.Entry(fields, textvariable=self.course_var).grid(row=1, column=1, sticky="ew", padx=5, pady=(4, 8))
        ttk.Entry(fields, textvariable=self.date_var).grid(row=1, column=2, sticky="ew", padx=5, pady=(4, 8))
        ttk.Combobox(fields, textvariable=self.status_var, values=("Present", "Absent", "Late"), state="readonly").grid(row=1, column=3, sticky="ew", padx=5, pady=(4, 8))

        actions = ttk.Frame(form, style="Card.TFrame")
        actions.pack(fill="x", pady=(4, 0))
        ttk.Button(actions, text="Save / Add Attendance", style="Primary.TButton", command=self.save).pack(side="left")
        ttk.Button(actions, text="Clear Form", command=self.clear_form).pack(side="left", padx=8)
        ttk.Button(actions, text="Refresh", command=self.refresh).pack(side="right")

        grid = ttk.Frame(card, style="Card.TFrame")
        grid.pack(fill="both", expand=True)
        self.tree = SecureTree(grid, show="headings", selectmode="browse")
        sy = ttk.Scrollbar(grid, orient="vertical", command=self.tree.yview)
        sx = ttk.Scrollbar(grid, orient="horizontal", command=self.tree.xview)
        self.tree.configure(yscrollcommand=sy.set, xscrollcommand=sx.set)
        self.tree.grid(row=0, column=0, sticky="nsew")
        sy.grid(row=0, column=1, sticky="ns")
        sx.grid(row=1, column=0, sticky="ew")
        grid.rowconfigure(0, weight=1); grid.columnconfigure(0, weight=1)
        self.tree.bind("<<TreeviewSelect>>", self.load_selected)
        self.refresh()

    def refresh(self):
        try:
            cols, data = fetch_rows(self.conn, "EXEC dbo.usp_sec_GetAttendance")
            required = {"StudentID", "FullName", "CourseCode", "SessionDate", "Status", "CourseID"}
            if not required.issubset(set(cols)):
                raise RuntimeError("Attendance query must return StudentID, FullName, CourseCode, SessionDate, Status and CourseID. Run the accompanying SQL update first.")
            self._last_cols = cols
            self.rows_by_iid.clear()
            self.tree.delete(*self.tree.get_children())
            visible = ["StudentID", "FullName", "CourseCode", "SessionDate", "Status"]
            self.tree["columns"] = visible
            for col in visible:
                self.tree.heading(col, text=col)
                self.tree.column(col, width=max(120, min(240, len(col) * 13)), anchor="center", stretch=True)
            indexes = {name: cols.index(name) for name in required}
            for row in data:
                values = [row[indexes[c]] for c in visible]
                iid = self.tree.insert("", "end", values=values)
                self.rows_by_iid[iid] = row
        except Exception as exc:
            messagebox.showerror("Attendance load failed", str(exc))

    def load_selected(self, _event=None):
        selected = self.tree.selection()
        if not selected:
            return
        row = self.rows_by_iid.get(selected[0])
        if row is None:
            return
        # CourseID is carried by the secured procedure but intentionally hidden in the grid.
        self.student_var.set(str(row[self._last_cols.index("StudentID")]))
        self.course_var.set(str(row[self._last_cols.index("CourseID")]))
        date_value = row[self._last_cols.index("SessionDate")]
        self.date_var.set(date_value.strftime("%Y-%m-%d") if hasattr(date_value, "strftime") else str(date_value)[:10])
        self.status_var.set(str(row[self._last_cols.index("Status")]))

    def save(self):
        from datetime import date
        try:
            student_id = int(self.student_var.get().strip())
            course_id = int(self.course_var.get().strip())
            session_date = self.date_var.get().strip()
            date.fromisoformat(session_date)
            status = self.status_var.get().strip()
            if status not in ("Present", "Absent", "Late"):
                raise ValueError("Choose Present, Absent or Late.")
            execute(self.conn, "EXEC dbo.usp_sec_SaveAttendance ?, ?, ?, ?", student_id, course_id, session_date, status)
            messagebox.showinfo("Saved", "Attendance was saved successfully.")
            self.refresh()
            self.clear_form()
        except ValueError as exc:
            messagebox.showwarning("Invalid input", str(exc) or "Enter valid Student ID, Course ID and date (YYYY-MM-DD).")
        except Exception as exc:
            messagebox.showerror("Save failed", str(exc))

    def clear_form(self):
        self.student_var.set("")
        self.course_var.set("")
        self.date_var.set("")
        self.status_var.set("Present")
        for item in self.tree.selection():
            self.tree.selection_remove(item)


class RoleRequestPage(ttk.Frame):
    def __init__(self, parent, conn):
        super().__init__(parent, padding=22); self.conn = conn
        ttk.Label(self, text="Request a Role Change", style="Title.TLabel").pack(anchor="w")
        ttk.Label(self, text="Your current permissions remain unchanged until an administrator approves the request.", style="Sub.TLabel").pack(anchor="w", pady=(3, 16))
        card = ttk.Frame(self, style="Card.TFrame", padding=22); card.pack(fill="x", anchor="n")
        ttk.Label(card, text="Requested role", background=WHITE).pack(anchor="w")
        self.role = ttk.Combobox(card, values=ROLES, state="readonly", width=35); self.role.pack(anchor="w", pady=(5, 15))
        ttk.Label(card, text="Reason / justification", background=WHITE).pack(anchor="w")
        self.reason = tk.Text(card, height=5, width=75, font=("Segoe UI", 10), relief="solid", bd=1, wrap="word")
        self.reason.pack(fill="x", pady=(5, 15))
        ttk.Label(card, text="Optional comments", background=WHITE).pack(anchor="w")
        self.comments = tk.Text(card, height=3, width=75, font=("Segoe UI", 10), relief="solid", bd=1, wrap="word")
        self.comments.pack(fill="x", pady=(5, 15))
        ttk.Button(card, text="Submit request", style="Primary.TButton", command=self.submit).pack(anchor="w")
    def submit(self):
        role = self.role.get(); reason = self.reason.get("1.0", "end").strip(); comments = self.comments.get("1.0", "end").strip()
        if not role or not reason:
            messagebox.showwarning("Required information", "Choose a role and enter a reason."); return
        try:
            text = reason + ("\nComments: " + comments if comments else "")
            execute(self.conn, "EXEC dbo.usp_sec_SubmitRoleRequest ?, ?", role, text)
            messagebox.showinfo("Submitted", "Your request was submitted for administrator review.")
            self.role.set(""); self.reason.delete("1.0", "end"); self.comments.delete("1.0", "end")
        except Exception as exc:
            messagebox.showerror("Request failed", str(exc))


class AdminRequestsPage(ttk.Frame):
    """Admin request inbox with a visible filter and full request history."""
    def __init__(self, parent, conn):
        super().__init__(parent, padding=22)
        self.conn = conn
        ttk.Label(self, text="Role Requests", style="Title.TLabel").pack(anchor="w")
        ttk.Label(self, text="Review pending requests or inspect the complete decision history.", style="Sub.TLabel").pack(anchor="w", pady=(3, 14))
        card = ttk.Frame(self, style="Card.TFrame", padding=14)
        card.pack(fill="both", expand=True)
        toolbar = ttk.Frame(card, style="Card.TFrame")
        toolbar.pack(fill="x", pady=(0, 12))
        ttk.Label(toolbar, text="Request view", style="Card.TLabel").pack(side="left", padx=(0, 8))
        self.view_mode = ttk.Combobox(toolbar, values=("Pending requests", "All requests"), state="readonly", width=20)
        self.view_mode.set("Pending requests")
        self.view_mode.pack(side="left")
        self.view_mode.bind("<<ComboboxSelected>>", lambda _e: self.refresh())
        ttk.Button(toolbar, text="Refresh", command=self.refresh).pack(side="right")
        ttk.Button(toolbar, text="Approve", style="Primary.TButton", command=lambda: self.decide(True)).pack(side="right", padx=6)
        ttk.Button(toolbar, text="Deny", command=lambda: self.decide(False)).pack(side="right", padx=6)
        grid = ttk.Frame(card, style="Card.TFrame")
        grid.pack(fill="both", expand=True)
        self.tree = SecureTree(grid, show="headings")
        sy = ttk.Scrollbar(grid, orient="vertical", command=self.tree.yview)
        sx = ttk.Scrollbar(grid, orient="horizontal", command=self.tree.xview)
        self.tree.configure(yscrollcommand=sy.set, xscrollcommand=sx.set)
        self.tree.grid(row=0, column=0, sticky="nsew")
        sy.grid(row=0, column=1, sticky="ns")
        sx.grid(row=1, column=0, sticky="ew")
        grid.rowconfigure(0, weight=1); grid.columnconfigure(0, weight=1)
        self.refresh()

    def refresh(self):
        try:
            if self.view_mode.get() == "All requests":
                cols, data = fetch_rows(self.conn, "EXEC dbo.usp_sec_GetAllRoleRequests")
            else:
                cols, data = fetch_rows(self.conn, "EXEC dbo.usp_sec_GetPendingRoleRequests")
            self.tree.delete(*self.tree.get_children())
            self.tree["columns"] = cols
            for col in cols:
                self.tree.heading(col, text=col)
                self.tree.column(col, width=max(125, min(280, len(col) * 13)), minwidth=100, anchor="center", stretch=True)
            for row in data:
                self.tree.insert("", "end", values=list(row))
        except Exception as exc:
            messagebox.showerror("Database error", str(exc))

    def decide(self, approve):
        selected = self.tree.selection()
        if not selected:
            messagebox.showwarning("Select request", "Select a pending request first."); return
        values = self.tree.item(selected[0], "values")
        if not values or str(values[-1]).lower() != "pending":
            messagebox.showwarning("Already reviewed", "Only pending requests can be approved or denied."); return
        try:
            execute(self.conn, "EXEC dbo.usp_sec_ReviewRoleRequest ?, ?", int(values[0]), 1 if approve else 0)
            messagebox.showinfo("Completed", "Request approved." if approve else "Request denied.")
            self.refresh()
        except Exception as exc:
            messagebox.showerror("Review failed", str(exc))


class AdminUsersPage(ttk.Frame):
    def __init__(self, parent, conn):
        super().__init__(parent, padding=22); self.conn = conn
        ttk.Label(self, text="User Management", style="Title.TLabel").pack(anchor="w")
        ttk.Label(self, text="Manage account status, roles and new system users.", style="Sub.TLabel").pack(anchor="w", pady=(3, 14))
        card = ttk.Frame(self, style="Card.TFrame", padding=12); card.pack(fill="both", expand=True)
        self.tree = SecureTree(card, columns=("UserID", "Username", "Role", "ClearanceLevel", "IsActive"), show="headings", height=10)
        for col, width in (("UserID", 75), ("Username", 180), ("Role", 130), ("ClearanceLevel", 140), ("IsActive", 100)):
            self.tree.heading(col, text=col); self.tree.column(col, width=width, anchor="center")
        self.tree.pack(fill="both", expand=True)
        actions = ttk.Frame(card, style="Card.TFrame"); actions.pack(fill="x", pady=12)
        self.new_role = ttk.Combobox(actions, values=ROLES, state="readonly", width=16); self.new_role.pack(side="left", padx=(0, 8))
        ttk.Button(actions, text="Change role", command=self.change_role).pack(side="left", padx=3)
        ttk.Button(actions, text="Enable", command=lambda: self.set_active(1)).pack(side="left", padx=3)
        ttk.Button(actions, text="Disable", command=lambda: self.set_active(0)).pack(side="left", padx=3)
        ttk.Button(actions, text="Refresh", command=self.refresh).pack(side="right")
        add = ttk.LabelFrame(self, text="Create user", padding=14); add.pack(fill="x", pady=(14, 0))
        self.fields = {}
        specs = (("Username", False), ("Password", True), ("Role", False), ("Student ID", False), ("Instructor ID", False))
        for i, (label, secret) in enumerate(specs):
            ttk.Label(add, text=label).grid(row=0, column=i, sticky="w", padx=5)
            if label == "Role": widget = ttk.Combobox(add, values=ROLES, state="readonly", width=15)
            else: widget = ttk.Entry(add, width=17, show="*" if secret else "")
            widget.grid(row=1, column=i, sticky="ew", padx=5, pady=5); self.fields[label] = widget
        ttk.Button(add, text="Add user", style="Primary.TButton", command=self.add_user).grid(row=1, column=5, padx=8)
        self.refresh()
    def refresh(self):
        try:
            _, data = fetch_rows(self.conn, "EXEC dbo.usp_sec_GetUsers")
            self.tree.delete(*self.tree.get_children())
            for row in data: self.tree.insert("", "end", values=list(row))
        except Exception as exc: messagebox.showerror("Database error", str(exc))
    def selected_id(self):
        sel = self.tree.selection()
        if not sel: messagebox.showwarning("Select user", "Select a user first."); return None
        return int(self.tree.item(sel[0], "values")[0])
    def change_role(self):
        uid = self.selected_id(); role = self.new_role.get()
        if uid is None: return
        if not role: messagebox.showwarning("Choose role", "Choose the new role first."); return
        try:
            execute(self.conn, "EXEC dbo.usp_sec_ChangeRole ?, ?", uid, role)
            messagebox.showinfo("Updated", "Role changed. It applies at the user's next login."); self.refresh()
        except Exception as exc: messagebox.showerror("Update failed", str(exc))
    def set_active(self, value):
        uid = self.selected_id()
        if uid is None: return
        try: execute(self.conn, "EXEC dbo.usp_sec_SetUserActive ?, ?", uid, value); self.refresh()
        except Exception as exc: messagebox.showerror("Update failed", str(exc))
    def add_user(self):
        v = {k: w.get().strip() for k, w in self.fields.items()}; password = self.fields["Password"].get(); role = v["Role"]
        if not (v["Username"] and password and role):
            messagebox.showwarning("Required", "Username, password and role are required."); return
        needed = {"Student": "Student ID", "Instructor": "Instructor ID"}.get(role)
        if needed and not v[needed].isdigit():
            messagebox.showwarning("Invalid ID", f"{needed} must be numeric for this role."); return
        student = int(v["Student ID"]) if role == "Student" else None
        instructor = int(v["Instructor ID"]) if role == "Instructor" else None
        try:
            execute(self.conn, "EXEC dbo.usp_sec_CreateUser ?, ?, ?, ?, ?, ?", v["Username"], password, role, CLEARANCE[role], student, instructor)
            messagebox.showinfo("Created", "User account created successfully.")
            for key, widget in self.fields.items():
                if key == "Role": widget.set("")
                else: widget.delete(0, "end")
            self.refresh()
        except Exception as exc: messagebox.showerror("Create failed", str(exc))


class SRMSApp:
    def __init__(self, root, conn, user):
        self.root, self.conn, self.user = root, conn, user
        apply_palette_globals()
        self.role = str(user.Role); self.username = str(getattr(user, "Username", "User"))
        root.title("SRMS | Secure Student Records Management System")
        sw, sh = root.winfo_screenwidth(), root.winfo_screenheight()
        root.geometry(f"{max(1050, min(1440, sw-80))}x{max(680, min(900, sh-100))}")
        root.minsize(1050, 680)
        if os.name == "nt":
            try: root.state("zoomed")
            except tk.TclError: pass
        root.configure(bg=BG)
        self.shell = tk.Frame(root, bg=BG); self.shell.pack(fill="both", expand=True)
        self.sidebar = tk.Frame(self.shell, bg=NAV, width=235); self.sidebar.pack(side="left", fill="y"); self.sidebar.pack_propagate(False)
        brand = tk.Frame(self.sidebar, bg=NAV); brand.pack(fill="x", padx=22, pady=(25, 30))
        tk.Label(brand, text="SRMS", bg=NAV, fg=WHITE, font=("Segoe UI", 23, "bold")).pack(anchor="w")
        tk.Label(brand, text="SECURE RECORDS SYSTEM", bg=NAV, fg="#9FB2C9", font=("Segoe UI", 8, "bold")).pack(anchor="w", pady=(2, 0))
        tk.Frame(self.sidebar, bg="#344960", height=1).pack(fill="x", padx=18, pady=(0, 18))
        self.nav = tk.Frame(self.sidebar, bg=NAV); self.nav.pack(fill="x", padx=12)
        self.content = tk.Frame(self.shell, bg=BG); self.content.pack(side="left", fill="both", expand=True)
        top = tk.Frame(self.content, bg=WHITE, height=66); top.pack(fill="x"); top.pack_propagate(False)
        tk.Label(top, text=f"Signed in as  {self.username}", bg=WHITE, fg=TEXT, font=("Segoe UI", 10, "bold")).pack(side="left", padx=25)
        tk.Label(top, text=self.role.upper(), bg="#EAF1FF", fg=PRIMARY, font=("Segoe UI", 9, "bold"), padx=12, pady=6).pack(side="right", padx=22, pady=15)
        self.theme_btn = tk.Button(top, text="☾ Dark mode" if not DARK else "☀ Light mode", command=self.toggle_theme, relief="flat", bg=WHITE, fg=PRIMARY, font=("Segoe UI", 9, "bold"), cursor="hand2")
        self.theme_btn.pack(side="right", padx=8, pady=12)
        self.page_host = tk.Frame(self.content, bg=BG); self.page_host.pack(fill="both", expand=True)
        self.pages = {}
        self.add_page("Overview", self.overview)
        self.add_page("Public Courses", lambda p: DataPage(p, conn, "Public Courses", "EXEC dbo.usp_sec_GetCourses"))
        if self.role == "Admin":
            self.add_page("Grades", lambda p: GradesPage(p, conn))
            self.add_page("User Management", lambda p: AdminUsersPage(p, conn))
            self.add_page("Role Requests", lambda p: AdminRequestsPage(p, conn))
        elif self.role == "Instructor":
            self.add_page("Grades", lambda p: GradesPage(p, conn))
            self.add_page("Attendance", lambda p: AttendancePage(p, conn))
        elif self.role == "TA":
            self.add_page("Assigned Students", lambda p: DataPage(p, conn, "Assigned Students", "SELECT * FROM dbo.vw_TA_Students"))
            self.add_page("Attendance", lambda p: DataPage(p, conn, "Attendance", "EXEC dbo.usp_sec_GetAttendance"))
        elif self.role == "Student":
            self.add_page("My Attendance", lambda p: DataPage(p, conn, "My Attendance", "EXEC dbo.usp_sec_GetMyAttendance"))
            self.add_page("Published Grades", lambda p: DataPage(p, conn, "Published Grades", "EXEC dbo.usp_sec_GetMyGrades"))
            self.add_page("Request Role Upgrade", lambda p: RoleRequestPage(p, conn))
        self.add_nav_button("Logout", self.logout, bottom=True)
        self.show_page("Overview")
    def toggle_theme(self):
        # Rebuild the complete widget tree so every classic Tk and ttk control
        # receives the same palette (including sidebar, header, tables and forms).
        global DARK
        DARK = not DARK
        settings = load_settings(); settings["dark_mode"] = DARK; save_settings(settings)
        current = getattr(self, "current_page", "Overview")
        root, conn, user = self.root, self.conn, self.user
        for child in root.winfo_children():
            child.destroy()
        setup_style(root)
        rebuilt = SRMSApp(root, conn, user)
        if current in rebuilt.pages:
            rebuilt.show_page(current)

    def add_page(self, name, factory):
        self.pages[name] = factory
        self.add_nav_button(name, lambda n=name: self.show_page(n))
    def add_nav_button(self, name, command, bottom=False):
        btn = tk.Button(self.nav, text=("↪  " if name == "Logout" else "▸  ") + name, command=command,
                        anchor="w", relief="flat", bd=0, bg=NAV, fg="#D5E0ED", activebackground=NAV_ACTIVE,
                        activeforeground=WHITE, font=("Segoe UI", 10, "bold"), padx=15, pady=12, cursor="hand2")
        if bottom: btn.pack(side="bottom", fill="x", padx=12, pady=18)
        else: btn.pack(fill="x", pady=2)
    def show_page(self, name):
        self.current_page = name
        # Destroy the previous page, create the requested page, and pack it
        # into the content area. Without pack(), Tkinter creates the widgets
        # but leaves the entire page invisible (blank workspace).
        for child in self.page_host.winfo_children():
            child.destroy()
        page = self.pages[name](self.page_host)
        page.pack(fill="both", expand=True)
    def overview(self, parent):
        frame = ttk.Frame(parent, padding=28); frame.pack(fill="both", expand=True)
        ttk.Label(frame, text="Overview", style="Title.TLabel").pack(anchor="w")
        ttk.Label(frame, text=f"Welcome, {self.username}. Your active application role is {self.role}.", style="Sub.TLabel").pack(anchor="w", pady=(4, 22))
        card = ttk.Frame(frame, style="Card.TFrame", padding=24); card.pack(fill="x")
        ttk.Label(card, text="Secure access workspace", background=WHITE, font=("Segoe UI", 14, "bold")).pack(anchor="w")
        ttk.Label(card, text="Use the navigation panel to open the records and actions permitted for your role.\nDatabase permissions are enforced by SQL Server stored procedures and role membership.",
                  background=WHITE, foreground=MUTED, justify="left").pack(anchor="w", pady=(9, 0))
        note = ttk.Frame(frame, style="Card.TFrame", padding=18); note.pack(fill="x", pady=16)
        ttk.Label(note, text="Clipboard protection enabled", background=WHITE, foreground="#18794E", font=("Segoe UI", 10, "bold")).pack(anchor="w")
        ttk.Label(note, text="Copy, cut and paste shortcuts are blocked on record tables. The application provides no export, print or download controls.", background=WHITE, foreground=MUTED, wraplength=800).pack(anchor="w", pady=(5, 0))
    def logout(self):
        try: self.conn.close()
        except Exception: pass
        self.root.destroy(); main()


def main():
    global DARK
    settings = load_settings(); DARK = bool(settings.get("dark_mode", False))
    apply_palette_globals()
    root = tk.Tk(); root.title("SRMS | Secure Login"); root.geometry("500x560"); root.resizable(False, False)
    setup_style(root); c = palette(); root.configure(bg=c["BG"])
    outer = tk.Frame(root, bg=c["BG"]); outer.pack(fill="both", expand=True, padx=34, pady=24)
    card = tk.Frame(outer, bg=c["WHITE"], highlightbackground=c["BORDER"], highlightthickness=1); card.pack(fill="both", expand=True)
    tk.Label(card, text="SRMS", bg=c["WHITE"], fg=c["NAV"], font=("Segoe UI", 29, "bold")).pack(anchor="w", padx=32, pady=(25, 0))
    tk.Label(card, text="SECURE STUDENT RECORDS MANAGEMENT", bg=c["WHITE"], fg=c["MUTED"], font=("Segoe UI", 8, "bold")).pack(anchor="w", padx=34, pady=(0, 20))
    form = tk.Frame(card, bg=c["WHITE"]); form.pack(fill="x", padx=32)
    tk.Label(form, text="Username", bg=c["WHITE"], fg=c["TEXT"], font=("Segoe UI", 9, "bold")).pack(anchor="w")
    username = ttk.Entry(form, font=("Segoe UI", 11)); username.pack(fill="x", ipady=6, pady=(5, 13))
    tk.Label(form, text="Password", bg=c["WHITE"], fg=c["TEXT"], font=("Segoe UI", 9, "bold")).pack(anchor="w")
    password = ttk.Entry(form, show="*", font=("Segoe UI", 11)); password.pack(fill="x", ipady=6, pady=(5, 8))
    show_var = tk.BooleanVar(value=False)
    tk.Checkbutton(form, text="Show password", variable=show_var, command=lambda: password.configure(show="" if show_var.get() else "*"), bg=c["WHITE"], fg=c["TEXT"], activebackground=c["WHITE"], selectcolor=c["WHITE"]).pack(anchor="w")
    remember_var = tk.BooleanVar(value=bool(settings.get("remember", False)))
    tk.Checkbutton(form, text="Remember this account on this computer", variable=remember_var, bg=c["WHITE"], fg=c["TEXT"], activebackground=c["WHITE"], selectcolor=c["WHITE"]).pack(anchor="w", pady=(4, 8))
    if settings.get("remember"):
        username.insert(0, settings.get("username", ""))
        try: password.insert(0, unprotect_password(settings.get("password_encrypted", "")))
        except Exception: pass
    def toggle_login_theme():
        global DARK
        DARK = not DARK; settings["dark_mode"] = DARK; save_settings(settings)
        messagebox.showinfo("Theme", "The selected theme will apply after reopening the login window.")
        root.destroy(); main()
    ttk.Button(form, text="Sign in securely", style="Primary.TButton", command=lambda: do_login()).pack(fill="x", pady=(12, 0))
    tk.Button(card, text="☾ / ☀  Toggle appearance", command=toggle_login_theme, bg=c["WHITE"], fg=c["PRIMARY"], relief="flat", font=("Segoe UI", 9, "bold")).pack(anchor="center", pady=(14, 4))
    tk.Label(card, text="Authorized users only  •  SQL Server protected access", bg=c["WHITE"], fg=c["MUTED"], font=("Segoe UI", 8)).pack(anchor="center", pady=12)
    def do_login():
        try:
            conn, user = connect(username.get().strip(), password.get())
            if remember_var.get():
                settings["remember"] = True; settings["username"] = username.get().strip()
                try: settings["password_encrypted"] = protect_password(password.get()) or ""
                except Exception: settings["password_encrypted"] = ""
            else:
                settings["remember"] = False; settings.pop("password_encrypted", None); settings["username"] = ""
            save_settings(settings)
            root.destroy(); app_root = tk.Tk(); setup_style(app_root); SRMSApp(app_root, conn, user); app_root.mainloop()
        except Exception as exc: messagebox.showerror("Login failed", str(exc))
    username.focus_set(); root.bind("<Return>", lambda _e: do_login()); root.mainloop()


if __name__ == "__main__":
    main()
