-- SRMS - Member 2 : Access Control & Authentication
-- Run AFTER the corrected Member1 database script, on a fresh SRMS database.
-- Attendance: Admin all courses; Instructor/TA assigned courses only.
-- Role changes synchronize ClearanceLevel: Instructor/TA=2, Student=1, Guest=0.

USE SRMS;
GO

-- 1) "guest" is a built-in database user in SQL Server, so the app account is renamed
UPDATE dbo.USERS SET Username = 'guest_user' WHERE Username = 'guest';
GO

-- 2) The five roles (prefix avoids a clash with the built-in "guest")
IF DATABASE_PRINCIPAL_ID('SRMS_Admin')      IS NULL CREATE ROLE SRMS_Admin;
IF DATABASE_PRINCIPAL_ID('SRMS_Instructor') IS NULL CREATE ROLE SRMS_Instructor;
IF DATABASE_PRINCIPAL_ID('SRMS_TA')         IS NULL CREATE ROLE SRMS_TA;
IF DATABASE_PRINCIPAL_ID('SRMS_Student')    IS NULL CREATE ROLE SRMS_Student;
IF DATABASE_PRINCIPAL_ID('SRMS_Guest')      IS NULL CREATE ROLE SRMS_Guest;
GO

-- 3) One SQL login + database user per app account, added to its role
DECLARE @acc TABLE (Username SYSNAME, Pwd NVARCHAR(128));
INSERT INTO @acc VALUES
 ('admin', 'Admin@2026'),     ('dr.sameh', 'Instr@2026'),  ('dr.hala', 'Instr@2026'),
 ('basmala', 'Student@2026'), ('ahmed', 'Student@2026'),   ('mohamed', 'Student@2026'),
 ('dema', 'Student@2026'),    ('mohanad', 'TaUser@2026'),  ('guest_user', 'Guest@2026');

DECLARE @u SYSNAME, @p NVARCHAR(128), @role SYSNAME, @sql NVARCHAR(MAX);

DECLARE c CURSOR LOCAL FAST_FORWARD FOR
    SELECT a.Username, a.Pwd, N'SRMS_' + u.Role
    FROM @acc a JOIN dbo.USERS u ON u.Username = a.Username;
OPEN c;
FETCH NEXT FROM c INTO @u, @p, @role;
WHILE @@FETCH_STATUS = 0
BEGIN
    IF SUSER_ID(@u) IS NULL
    BEGIN
        -- CHECK_POLICY = OFF only because these are demo passwords
        SET @sql = N'CREATE LOGIN ' + QUOTENAME(@u) + N' WITH PASSWORD = '
                 + QUOTENAME(@p, '''') + N', CHECK_POLICY = OFF;';
        EXEC (@sql);
    END

    IF DATABASE_PRINCIPAL_ID(@u) IS NULL
    BEGIN
        SET @sql = N'CREATE USER ' + QUOTENAME(@u) + N' FOR LOGIN ' + QUOTENAME(@u) + N';';
        EXEC (@sql);
    END

    SET @sql = N'ALTER ROLE ' + QUOTENAME(@role) + N' ADD MEMBER ' + QUOTENAME(@u) + N';';
    EXEC (@sql);

    FETCH NEXT FROM c INTO @u, @p, @role;
END
CLOSE c;
DEALLOCATE c;
GO

-- Stored procedures that check the caller's role
-- No EXECUTE AS here on purpose: USER_NAME() and IS_ROLEMEMBER() must see the real caller.

USE SRMS;
GO

---------------- Admin ----------------
CREATE OR ALTER PROCEDURE usp_sec_AddStudent
    @StudentNumber VARCHAR(20), @FullName NVARCHAR(100), @Email NVARCHAR(100),
    @Phone VARCHAR(20), @Department NVARCHAR(50)
AS
BEGIN
    IF ISNULL(IS_ROLEMEMBER('SRMS_Admin'), 0) = 0
        THROW 50003, 'Access denied.', 1;
    EXEC usp_AddStudent @StudentNumber, @FullName, @Email, @Phone, @Department;
END
GO

CREATE OR ALTER PROCEDURE usp_sec_GetStudents
AS
BEGIN
    IF ISNULL(IS_ROLEMEMBER('SRMS_Admin'), 0) = 0
        THROW 50003, 'Access denied.', 1;
    EXEC usp_GetStudents;
END
GO

CREATE OR ALTER PROCEDURE usp_sec_AddInstructor
    @FullName NVARCHAR(100), @Email NVARCHAR(100), @Phone VARCHAR(20), @Department NVARCHAR(50)
AS
BEGIN
    IF ISNULL(IS_ROLEMEMBER('SRMS_Admin'), 0) = 0
        THROW 50003, 'Access denied.', 1;
    EXEC usp_AddInstructor @FullName, @Email, @Phone, @Department;
END
GO

---------------- Admin and Instructor: grades ----------------
-- Admin can manage all grades; each Instructor is restricted to assigned courses.
CREATE OR ALTER PROCEDURE usp_sec_SaveGrade
    @StudentID INT, @CourseID INT, @Grade DECIMAL(5,2), @IsPublished BIT = 0
AS
BEGIN
    DECLARE @IsAdmin INT = ISNULL(IS_ROLEMEMBER('SRMS_Admin'), 0),
            @IsInstructor INT = ISNULL(IS_ROLEMEMBER('SRMS_Instructor'), 0);

    IF @IsAdmin = 0 AND
       (@IsInstructor = 0 OR NOT EXISTS (
            SELECT 1 FROM COURSE c
            JOIN USERS u ON u.InstructorID = c.InstructorID
            WHERE c.CourseID = @CourseID AND u.Username = USER_NAME()))
        THROW 50003, 'Access denied.', 1;

    EXEC usp_SaveGrade @StudentID, @CourseID, @Grade, @IsPublished;
END
GO

CREATE OR ALTER PROCEDURE usp_sec_GetGrades
AS
BEGIN
    DECLARE @IsAdmin INT = ISNULL(IS_ROLEMEMBER('SRMS_Admin'), 0),
            @IsInstructor INT = ISNULL(IS_ROLEMEMBER('SRMS_Instructor'), 0);

    IF @IsAdmin = 0 AND @IsInstructor = 0
        THROW 50003, 'Access denied.', 1;

    CREATE TABLE #g (FullName NVARCHAR(100), CourseCode NVARCHAR(10), Grade DECIMAL(5,2), IsPublished BIT);
    INSERT INTO #g EXEC usp_GetGrades;

    IF @IsAdmin = 1
        SELECT * FROM #g;
    ELSE
        SELECT g.*
        FROM #g g
        JOIN COURSE c ON c.CourseCode = g.CourseCode
        JOIN USERS u ON u.InstructorID = c.InstructorID
        WHERE u.Username = USER_NAME();
END
GO

---------------- Admin, TA and Instructor : attendance ----------------
CREATE OR ALTER PROCEDURE usp_sec_SaveAttendance
    @StudentID INT, @CourseID INT, @SessionDate DATE, @Status NVARCHAR(10)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @IsAdmin INT = ISNULL(IS_ROLEMEMBER('SRMS_Admin'), 0),
            @IsTA INT = ISNULL(IS_ROLEMEMBER('SRMS_TA'), 0),
            @IsInstructor INT = ISNULL(IS_ROLEMEMBER('SRMS_Instructor'), 0);

    IF @IsAdmin = 0 AND @IsTA = 0 AND @IsInstructor = 0
        THROW 50003, 'Access denied.', 1;

    IF @Status NOT IN ('Present', 'Absent', 'Late')
        THROW 50007, 'Invalid attendance status.', 1;

    IF NOT EXISTS (SELECT 1 FROM STUDENT WHERE StudentID = @StudentID)
       OR NOT EXISTS (SELECT 1 FROM COURSE WHERE CourseID = @CourseID)
        THROW 50008, 'Student or course not found.', 1;

    -- Admin may manage all courses; Instructor/TA only their assigned courses.
    IF @IsAdmin = 0 AND NOT EXISTS (
        SELECT 1
        FROM COURSE c
        JOIN USERS u ON u.Username = USER_NAME()
        WHERE c.CourseID = @CourseID
          AND ((@IsTA = 1 AND c.TA_UserID = u.UserID)
            OR (@IsInstructor = 1 AND c.InstructorID = u.InstructorID))
    )
        THROW 50003, 'Access denied for this course.', 1;

    IF NOT EXISTS (SELECT 1 FROM ATTENDANCE
                   WHERE StudentID = @StudentID AND CourseID = @CourseID
                     AND SessionDate = @SessionDate)
        INSERT INTO ATTENDANCE (StudentID, CourseID, SessionDate, Status)
        VALUES (@StudentID, @CourseID, @SessionDate, @Status);
    ELSE
        UPDATE ATTENDANCE SET Status = @Status
        WHERE StudentID = @StudentID AND CourseID = @CourseID
          AND SessionDate = @SessionDate;
END
GO

CREATE OR ALTER PROCEDURE usp_sec_GetAttendance
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @IsAdmin INT = ISNULL(IS_ROLEMEMBER('SRMS_Admin'), 0),
            @IsTA INT = ISNULL(IS_ROLEMEMBER('SRMS_TA'), 0),
            @IsInstructor INT = ISNULL(IS_ROLEMEMBER('SRMS_Instructor'), 0);
    IF @IsAdmin = 0 AND @IsTA = 0 AND @IsInstructor = 0
        THROW 50003, 'Access denied.', 1;

    SELECT a.StudentID, s.FullName, c.CourseCode, a.SessionDate, a.Status
    FROM ATTENDANCE a
    JOIN STUDENT s ON s.StudentID = a.StudentID
    JOIN COURSE c ON c.CourseID = a.CourseID
    LEFT JOIN USERS u ON u.Username = USER_NAME()
    WHERE @IsAdmin = 1
       OR (@IsTA = 1 AND c.TA_UserID = u.UserID)
       OR (@IsInstructor = 1 AND c.InstructorID = u.InstructorID);
END
GO

---------------- Student (own data only) ----------------
CREATE OR ALTER PROCEDURE usp_sec_GetMyProfile
AS
BEGIN
    IF ISNULL(IS_ROLEMEMBER('SRMS_Student'), 0) = 0
        THROW 50003, 'Access denied.', 1;

    CREATE TABLE #s (StudentID INT, StudentNumber VARCHAR(20), FullName NVARCHAR(100),
                     Email NVARCHAR(100), Phone VARCHAR(20), Department NVARCHAR(50));
    INSERT INTO #s EXEC usp_GetStudents;

    SELECT * FROM #s
    WHERE StudentID = (SELECT StudentID FROM USERS WHERE Username = USER_NAME());
END
GO

CREATE OR ALTER PROCEDURE usp_sec_GetMyGrades
AS
BEGIN
    DECLARE @id INT = (SELECT StudentID FROM USERS WHERE Username = USER_NAME());
    IF ISNULL(IS_ROLEMEMBER('SRMS_Student'), 0) = 0 OR @id IS NULL
        THROW 50003, 'Access denied.', 1;   -- NULL would return everyone's grades
    EXEC usp_GetGrades @StudentID = @id, @PublishedOnly = 1;
END
GO

CREATE OR ALTER PROCEDURE usp_sec_GetMyAttendance
AS
BEGIN
    IF ISNULL(IS_ROLEMEMBER('SRMS_Student'), 0) = 0
        THROW 50003, 'Access denied.', 1;

    SELECT c.CourseCode, a.SessionDate, a.Status
    FROM ATTENDANCE a
    JOIN COURSE c ON c.CourseID  = a.CourseID
    JOIN USERS  u ON u.StudentID = a.StudentID
    WHERE u.Username = USER_NAME();
END
GO

---------------- Public course information (all five roles) ----------------
CREATE OR ALTER PROCEDURE usp_sec_GetCourses
AS
BEGIN
    IF ISNULL(IS_ROLEMEMBER('SRMS_Admin'),0) + ISNULL(IS_ROLEMEMBER('SRMS_Instructor'),0)
     + ISNULL(IS_ROLEMEMBER('SRMS_TA'),0) + ISNULL(IS_ROLEMEMBER('SRMS_Student'),0)
     + ISNULL(IS_ROLEMEMBER('SRMS_Guest'),0) = 0
        THROW 50003, 'Access denied.', 1;
    SELECT CourseCode, CourseName, Description, CreditHours
    FROM COURSE
    WHERE Classification = 0;
END
GO

---------------- Login and role detection ----------------
-- The app connects with the user's own SQL login, then calls this
CREATE OR ALTER PROCEDURE usp_sec_Login
    @Password NVARCHAR(128)
AS
BEGIN
    DECLARE @me NVARCHAR(50) = USER_NAME();
    EXEC usp_Login @me, @Password;   -- no row = wrong password or inactive
END
GO

---------------- Admin : user management ----------------
CREATE OR ALTER PROCEDURE usp_sec_GetUsers
AS
BEGIN
    IF ISNULL(IS_ROLEMEMBER('SRMS_Admin'), 0) = 0
        THROW 50003, 'Access denied.', 1;
    SELECT UserID, Username, Role, ClearanceLevel, IsActive FROM USERS;
END
GO

CREATE OR ALTER PROCEDURE usp_sec_CreateUser
    @Username NVARCHAR(50), @Password NVARCHAR(128), @Role NVARCHAR(20), @Clearance TINYINT,
    @StudentID INT = NULL, @InstructorID INT = NULL
AS
BEGIN
    SET XACT_ABORT ON;
    IF ISNULL(IS_ROLEMEMBER('SRMS_Admin'), 0) = 0
        THROW 50003, 'Access denied.', 1;
    IF @Role NOT IN ('Instructor','TA','Student','Guest')
        THROW 50004, 'Role must be Instructor, TA, Student or Guest.', 1;
    IF SUSER_ID(@Username) IS NOT NULL
        THROW 50005, 'This username is already used.', 1;

    DECLARE @sql NVARCHAR(MAX) =
          N'CREATE LOGIN ' + QUOTENAME(@Username) + N' WITH PASSWORD = ' + QUOTENAME(@Password, '''')
        + N', DEFAULT_DATABASE = SRMS; CREATE USER ' + QUOTENAME(@Username)
        + N' FOR LOGIN ' + QUOTENAME(@Username)
        + N'; ALTER ROLE ' + QUOTENAME(N'SRMS_' + @Role) + N' ADD MEMBER ' + QUOTENAME(@Username) + N';';

    BEGIN TRANSACTION;
        EXEC usp_CreateUser @Username, @Password, @Role, @Clearance, @StudentID, @InstructorID;
        EXEC (@sql);
    COMMIT;
END
GO

CREATE OR ALTER PROCEDURE usp_sec_ChangeRole
    @UserID INT, @NewRole NVARCHAR(20)
AS
BEGIN
    SET XACT_ABORT ON;
    IF ISNULL(IS_ROLEMEMBER('SRMS_Admin'), 0) = 0
        THROW 50003, 'Access denied.', 1;
    IF @NewRole NOT IN ('Instructor','TA','Student','Guest')
        THROW 50004, 'Role must be Instructor, TA, Student or Guest.', 1;

    DECLARE @u SYSNAME, @old NVARCHAR(20);
    SELECT @u = Username, @old = Role FROM USERS WHERE UserID = @UserID;
    IF @u IS NULL OR @old = 'Admin'
        THROW 50006, 'User not found, or is an Admin.', 1;
    IF @old = @NewRole RETURN;

    DECLARE @sql NVARCHAR(MAX) =
          N'ALTER ROLE ' + QUOTENAME(N'SRMS_' + @old) + N' DROP MEMBER ' + QUOTENAME(@u)
        + N'; ALTER ROLE ' + QUOTENAME(N'SRMS_' + @NewRole) + N' ADD MEMBER ' + QUOTENAME(@u) + N';';

    BEGIN TRANSACTION;
        UPDATE USERS
        SET Role = @NewRole,
            ClearanceLevel = CASE @NewRole
                WHEN 'Instructor' THEN 2 WHEN 'TA' THEN 2
                WHEN 'Student' THEN 1 WHEN 'Guest' THEN 0 END
        WHERE UserID = @UserID;
        EXEC (@sql);
    COMMIT;
END
GO

CREATE OR ALTER PROCEDURE usp_sec_SetUserActive
    @UserID INT, @IsActive BIT
AS
BEGIN
    SET XACT_ABORT ON;
    IF ISNULL(IS_ROLEMEMBER('SRMS_Admin'), 0) = 0
        THROW 50003, 'Access denied.', 1;

    DECLARE @u SYSNAME = (SELECT Username FROM USERS WHERE UserID = @UserID AND Role <> 'Admin');
    IF @u IS NULL
        THROW 50006, 'User not found, or is an Admin.', 1;

    DECLARE @sql NVARCHAR(MAX) = N'ALTER LOGIN ' + QUOTENAME(@u)
        + CASE WHEN @IsActive = 1 THEN N' ENABLE;' ELSE N' DISABLE;' END;

    BEGIN TRANSACTION;
        UPDATE USERS SET IsActive = @IsActive WHERE UserID = @UserID;
        EXEC (@sql);
    COMMIT;
END
GO

---------------- Permissions : GRANT / REVOKE / DENY ----------------
-- Permissions the Admin needs to manage accounts
USE master;
GO
GRANT ALTER ANY LOGIN TO [admin];
GO
USE SRMS;
GO
GRANT ALTER ANY USER TO SRMS_Admin;
GRANT ALTER ANY ROLE TO SRMS_Admin;

-- Everyone: login and public courses
GRANT EXECUTE ON usp_sec_Login      TO SRMS_Admin, SRMS_Instructor, SRMS_TA, SRMS_Student, SRMS_Guest;
GRANT EXECUTE ON usp_sec_GetCourses TO SRMS_Admin, SRMS_Instructor, SRMS_TA, SRMS_Student, SRMS_Guest;

-- Admin
GRANT EXECUTE ON usp_sec_GetUsers      TO SRMS_Admin;
GRANT EXECUTE ON usp_sec_CreateUser    TO SRMS_Admin;
GRANT EXECUTE ON usp_sec_ChangeRole    TO SRMS_Admin;
GRANT EXECUTE ON usp_sec_SetUserActive TO SRMS_Admin;
GRANT EXECUTE ON usp_sec_AddStudent    TO SRMS_Admin;
GRANT EXECUTE ON usp_sec_GetStudents   TO SRMS_Admin;
GRANT EXECUTE ON usp_sec_AddInstructor TO SRMS_Admin;

-- Grades: Admin all courses; Instructor assigned courses only
GRANT EXECUTE ON usp_sec_SaveGrade TO SRMS_Admin, SRMS_Instructor;
GRANT EXECUTE ON usp_sec_GetGrades TO SRMS_Admin, SRMS_Instructor;

-- Attendance
GRANT EXECUTE ON usp_sec_GetAttendance TO SRMS_Admin, SRMS_Instructor, SRMS_TA;

-- TA
GRANT EXECUTE ON usp_sec_SaveAttendance TO SRMS_Admin, SRMS_Instructor, SRMS_TA;

-- Student
GRANT EXECUTE ON usp_sec_GetMyProfile    TO SRMS_Student;
GRANT EXECUTE ON usp_sec_GetMyGrades     TO SRMS_Student;
GRANT EXECUTE ON usp_sec_GetMyAttendance TO SRMS_Student;

-- REVOKE: remove any grade permission the TA may have been given
REVOKE EXECUTE ON usp_sec_SaveGrade FROM SRMS_TA;
REVOKE EXECUTE ON usp_sec_GetGrades FROM SRMS_TA;

-- DENY: no direct table access (procedures still work through ownership chaining)
DENY SELECT, INSERT, UPDATE, DELETE ON STUDENT    TO SRMS_Admin, SRMS_Instructor, SRMS_TA, SRMS_Student, SRMS_Guest;
DENY SELECT, INSERT, UPDATE, DELETE ON INSTRUCTOR TO SRMS_Admin, SRMS_Instructor, SRMS_TA, SRMS_Student, SRMS_Guest;
DENY SELECT, INSERT, UPDATE, DELETE ON COURSE     TO SRMS_Admin, SRMS_Instructor, SRMS_TA, SRMS_Student, SRMS_Guest;
DENY SELECT, INSERT, UPDATE, DELETE ON GRADES     TO SRMS_Admin, SRMS_Instructor, SRMS_TA, SRMS_Student, SRMS_Guest;
DENY SELECT, INSERT, UPDATE, DELETE ON ATTENDANCE TO SRMS_Admin, SRMS_Instructor, SRMS_TA, SRMS_Student, SRMS_Guest;
DENY SELECT, INSERT, UPDATE, DELETE ON USERS      TO SRMS_Admin, SRMS_Instructor, SRMS_TA, SRMS_Student, SRMS_Guest;

-- DENY: Member 1's procedures have no role check, so no direct calls
DENY EXECUTE ON usp_AddStudent    TO public;
DENY EXECUTE ON usp_GetStudents   TO public;
DENY EXECUTE ON usp_AddInstructor TO public;
DENY EXECUTE ON usp_SaveGrade     TO public;
DENY EXECUTE ON usp_GetGrades     TO public;
DENY EXECUTE ON usp_CreateUser    TO public;
DENY EXECUTE ON usp_Login         TO public;
GO

---------------- Access tests (look at the LAST table) ----------------
DECLARE @t TABLE (Id INT IDENTITY, UserName SYSNAME, Test NVARCHAR(60), Cmd NVARCHAR(300),
                  Allowed BIT, Result VARCHAR(4));
INSERT INTO @t (UserName, Test, Cmd, Allowed) VALUES
 ('basmala',    'Student reads own grades',        N'EXEC usp_sec_GetMyGrades', 1),
 ('guest_user', 'Guest reads courses',             N'EXEC usp_sec_GetCourses', 1),
 ('basmala',    'Student reads GRADES table',      N'SELECT * FROM GRADES', 0),
 ('basmala',    'Student lists users',             N'EXEC usp_sec_GetUsers', 0),
 ('ahmed',      'Student calls raw usp_GetGrades', N'EXEC usp_GetGrades', 0),
 ('mohanad',    'TA reads grades',                 N'EXEC usp_sec_GetGrades', 0),
 ('mohanad',    'TA saves a grade',                N'EXEC usp_sec_SaveGrade 1, 1, 100', 0),
 ('mohanad',    'TA attendance in other course',   N'EXEC usp_sec_SaveAttendance 1, 2, ''2026-10-18'', ''Present''', 0),
 ('dr.hala',    'Instructor grades other course',  N'EXEC usp_sec_SaveGrade 1, 1, 50', 0),
 ('guest_user', 'Guest reads students',            N'EXEC usp_sec_GetStudents', 0);

DECLARE @i INT = 1, @user SYSNAME, @cmd NVARCHAR(300), @ok BIT, @err INT;
WHILE @i <= (SELECT COUNT(*) FROM @t)
BEGIN
    SELECT @user = UserName, @cmd = Cmd, @ok = Allowed FROM @t WHERE Id = @i;
    SET @err = 0;
    EXECUTE AS USER = @user;
    BEGIN TRY EXEC sys.sp_executesql @cmd; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    REVERT;
    UPDATE @t SET Result = CASE WHEN (@ok = 1 AND @err = 0) OR (@ok = 0 AND @err IN (229, 50003))
                                THEN 'PASS' ELSE 'FAIL' END
    WHERE Id = @i;
    SET @i += 1;
END

SELECT UserName, Test, Result FROM @t ORDER BY Id;
GO
