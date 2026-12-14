"""SRMS - Admin user-management screen (Member 2).  Needs: pip install pyodbc"""
import tkinter as tk
from tkinter import ttk, messagebox
import pyodbc

SERVER = r"localhost\SQLEXPRESS"
ROLES = ["Instructor", "TA", "Student", "Guest"]
CLEARANCE = {"Instructor": 2, "TA": 2, "Student": 1, "Guest": 0}


def connect(username, password):
    """Secure login. Returns (connection, user row with .Role and .ClearanceLevel)."""
    drivers = pyodbc.drivers()
    driver = next((d for d in ("ODBC Driver 18 for SQL Server", "ODBC Driver 17 for SQL Server",
                               "SQL Server") if d in drivers), None)
    if driver is None:
        raise RuntimeError("No SQL Server ODBC driver is installed.")
    quote = lambda v: "{" + v.replace("}", "}}") + "}"
    conn = pyodbc.connect(
        f"DRIVER={{{driver}}};SERVER={SERVER};DATABASE=SRMS;UID={quote(username)};"
        f"PWD={quote(password)};TrustServerCertificate=yes", autocommit=True)
    user = conn.cursor().execute("EXEC usp_sec_Login ?", password).fetchone()
    if user is None:
        conn.close()
        raise RuntimeError("Wrong password or inactive account.")
    return conn, user


class AdminFrame(ttk.Frame):
    """User management. Member 5 can place this frame inside the main GUI."""

    def __init__(self, parent, conn):
        super().__init__(parent, padding=10)
        self.conn = conn

        cols = ("UserID", "Username", "Role", "Clearance", "Active")
        self.table = ttk.Treeview(self, columns=cols, show="headings", height=12)
        for c in cols:
            self.table.heading(c, text=c)
            self.table.column(c, width=110, anchor="center")
        self.table.pack(fill="both", expand=True)

        edit = ttk.LabelFrame(self, text="Selected user", padding=8)
        edit.pack(fill="x", pady=8)
        self.new_role = ttk.Combobox(edit, values=ROLES, state="readonly", width=14)
        self.new_role.pack(side="left")
        ttk.Button(edit, text="Change role", command=self.change_role).pack(side="left", padx=5)
        ttk.Button(edit, text="Enable", command=lambda: self.set_active(1)).pack(side="left")
        ttk.Button(edit, text="Disable", command=lambda: self.set_active(0)).pack(side="left", padx=5)

        add = ttk.LabelFrame(self, text="Add user", padding=8)
        add.pack(fill="x")
        labels = ["Username", "Password", "Role", "Student ID", "Instructor ID"]
        self.fields = {}
        for i, name in enumerate(labels):
            ttk.Label(add, text=name).grid(row=i, column=0, sticky="w")
            if name == "Role":
                widget = ttk.Combobox(add, values=ROLES, state="readonly", width=28)
            else:
                widget = ttk.Entry(add, width=31, show="*" if name == "Password" else "")
            widget.grid(row=i, column=1, pady=2, padx=5)
            self.fields[name] = widget
        ttk.Button(add, text="Add user", command=self.add_user).grid(row=len(labels), column=1, sticky="e")

        self.refresh()

    def run(self, sql, *params):
        """Runs a procedure and shows the database error if it is refused."""
        try:
            self.conn.cursor().execute(sql, *params)
        except pyodbc.Error as e:
            messagebox.showerror("Database error", str(e.args[-1]))
            return False
        self.refresh()
        return True

    def refresh(self):
        self.table.delete(*self.table.get_children())
        for r in self.conn.cursor().execute("EXEC usp_sec_GetUsers").fetchall():
            self.table.insert("", "end", values=(r.UserID, r.Username, r.Role, r.ClearanceLevel,
                                                 "Yes" if r.IsActive else "No"))

    def selected_id(self):
        sel = self.table.selection()
        if not sel:
            messagebox.showwarning("Admin", "Select a user first.")
            return None
        return int(self.table.item(sel[0], "values")[0])

    def change_role(self):
        uid = self.selected_id()
        if uid is None or not self.new_role.get():
            return
        if self.run("EXEC usp_sec_ChangeRole ?, ?", uid, self.new_role.get()):
            messagebox.showinfo("Admin", "Role changed. It applies at the user's next login.")

    def set_active(self, value):
        uid = self.selected_id()
        if uid is not None:
            self.run("EXEC usp_sec_SetUserActive ?, ?", uid, value)

    def add_user(self):
        v = {name: w.get().strip() for name, w in self.fields.items() if name != "Password"}
        password = self.fields["Password"].get()
        role = v["Role"]
        if not (v["Username"] and password and role):
            messagebox.showwarning("Admin", "Username, password and role are required.")
            return
        needed = {"Student": "Student ID", "Instructor": "Instructor ID"}.get(role)
        if needed and not v[needed].isdigit():
            messagebox.showwarning("Admin", f"{needed} must be a number for this role.")
            return
        student = int(v["Student ID"]) if role == "Student" else None
        instructor = int(v["Instructor ID"]) if role == "Instructor" else None
        if self.run("EXEC usp_sec_CreateUser ?, ?, ?, ?, ?, ?", v["Username"], password,
                    role, CLEARANCE[role], student, instructor):
            messagebox.showinfo("Admin", "User added.")
            for name, w in self.fields.items():
                if name != "Role":
                    w.delete(0, "end")


def main():
    root = tk.Tk()
    root.title("SRMS - Admin")
    login = ttk.Frame(root, padding=20)
    login.pack()
    ttk.Label(login, text="Username").grid(row=0, column=0, sticky="w")
    ttk.Label(login, text="Password").grid(row=1, column=0, sticky="w")
    user_box = ttk.Entry(login)
    pwd_box = ttk.Entry(login, show="*")
    user_box.grid(row=0, column=1, padx=5, pady=3)
    pwd_box.grid(row=1, column=1, padx=5, pady=3)

    def do_login():
        try:
            conn, user = connect(user_box.get().strip(), pwd_box.get())
        except Exception as e:
            messagebox.showerror("Login failed", str(e))
            return
        if user.Role != "Admin":
            conn.close()
            messagebox.showerror("Access denied", "This screen is for the Admin only.")
            return
        login.destroy()
        AdminFrame(root, conn).pack(fill="both", expand=True)

    ttk.Button(login, text="Login", command=do_login).grid(row=2, column=1, sticky="e")
    root.mainloop()


if __name__ == "__main__":
    main()
