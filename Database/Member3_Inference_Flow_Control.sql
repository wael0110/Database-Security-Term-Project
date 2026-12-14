-- SRMS - Member 3 : Inference Control and Flow Control
-- Run AFTER Member1 script and Member2_RBAC.sql
-- Levels: 0 = Unclassified, 1 = Confidential, 2 = Secret, 3 = Top Secret

USE SRMS;
GO

---------------- 1) Restricted views for TA ----------------
-- No grades and no phone here.
-- There is no enrollment table, so "students of a course" = students
-- who have attendance or a grade record in it.
CREATE OR ALTER VIEW vw_TA_Students
AS
    SELECT DISTINCT s.StudentID, s.FullName, s.Email, s.Department, c.CourseCode
    FROM COURSE c
    JOIN USERS u ON u.UserID = c.TA_UserID
    JOIN (SELECT StudentID, CourseID FROM ATTENDANCE
          UNION
          SELECT StudentID, CourseID FROM GRADES) x ON x.CourseID = c.CourseID
    JOIN STUDENT s ON s.StudentID = x.StudentID
    WHERE u.Username = USER_NAME();
GO

CREATE OR ALTER VIEW vw_TA_Attendance
AS
    SELECT a.StudentID, s.FullName, c.CourseCode, a.SessionDate, a.Status
    FROM ATTENDANCE a
    JOIN STUDENT s ON s.StudentID = a.StudentID
    JOIN COURSE  c ON c.CourseID  = a.CourseID
    JOIN USERS   u ON u.UserID    = c.TA_UserID
    WHERE u.Username = USER_NAME();
GO

---------------- 2) Restricted views for Student (own rows only) ----------------
CREATE OR ALTER VIEW vw_Student_Profile
AS
    SELECT s.StudentID, s.FullName, s.Email, s.Department
    FROM STUDENT s
    JOIN USERS u ON u.StudentID = s.StudentID
    WHERE u.Username = USER_NAME();
GO

CREATE OR ALTER VIEW vw_Student_Attendance
AS
    SELECT c.CourseCode, a.SessionDate, a.Status
    FROM ATTENDANCE a
    JOIN COURSE c ON c.CourseID  = a.CourseID
    JOIN USERS  u ON u.StudentID = a.StudentID
    WHERE u.Username = USER_NAME();
GO

---------------- 3) Inference control: Query Set Size = 3 ----------------
-- Helper: published grades of one course, without names.
-- The key is always closed, even if the SELECT fails.
CREATE OR ALTER PROCEDURE usp_inf_PublishedGrades
    @CourseID INT
WITH EXECUTE AS OWNER
AS
BEGIN
    SET NOCOUNT ON;
    BEGIN TRY
        OPEN SYMMETRIC KEY SRMS_AES_Key DECRYPTION BY CERTIFICATE SRMS_Cert;
        SELECT s.Department,
               CONVERT(DECIMAL(5,2), CONVERT(VARCHAR(10), DecryptByKey(g.GradeEnc)))
        FROM GRADES g
        JOIN STUDENT s ON s.StudentID = g.StudentID
        WHERE g.CourseID = @CourseID AND g.IsPublished = 1;
        CLOSE SYMMETRIC KEY SRMS_AES_Key;
    END TRY
    BEGIN CATCH
        IF EXISTS (SELECT 1 FROM sys.openkeys WHERE key_name = 'SRMS_AES_Key')
            CLOSE SYMMETRIC KEY SRMS_AES_Key;
        THROW;
    END CATCH
END
GO

-- Average only. No MIN / MAX because they show a real student's grade.
CREATE OR ALTER PROCEDURE usp_sec_GradeStats
    @CourseID INT, @Department NVARCHAR(50) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    -- Role check
    IF ISNULL(IS_ROLEMEMBER('SRMS_Admin'), 0) = 0
       AND ISNULL(IS_ROLEMEMBER('SRMS_Instructor'), 0) = 0
       AND ISNULL(IS_ROLEMEMBER('SRMS_Student'), 0) = 0
        THROW 50003, 'Access denied.', 1;

    -- Course check (Admin: all courses)
    IF ISNULL(IS_ROLEMEMBER('SRMS_Admin'), 0) = 0
    BEGIN
        -- Instructor: only his own courses
        IF ISNULL(IS_ROLEMEMBER('SRMS_Instructor'), 0) = 1 AND NOT EXISTS (
            SELECT 1 FROM COURSE c
            JOIN USERS u ON u.InstructorID = c.InstructorID
            WHERE c.CourseID = @CourseID AND u.Username = USER_NAME())
            THROW 50003, 'Access denied for this course.', 1;

        -- Student: only courses where he has a published grade
        IF ISNULL(IS_ROLEMEMBER('SRMS_Student'), 0) = 1 AND NOT EXISTS (
            SELECT 1 FROM GRADES g
            JOIN USERS u ON u.StudentID = g.StudentID
            WHERE g.CourseID = @CourseID AND g.IsPublished = 1
              AND u.Username = USER_NAME())
            THROW 50003, 'Access denied for this course.', 1;
    END

    CREATE TABLE #g (Department NVARCHAR(50), Grade DECIMAL(5,2));
    INSERT INTO #g EXEC usp_inf_PublishedGrades @CourseID;

    DECLARE @total INT = (SELECT COUNT(*) FROM #g);
    DECLARE @group INT = (SELECT COUNT(*) FROM #g
                          WHERE @Department IS NULL OR Department = @Department);

    -- Rule 1: the group itself is too small
    IF @group < 3
        THROW 50010, 'Blocked: fewer than 3 students in this result.', 1;

    -- Rule 2: the students left outside are 1 or 2, so someone could
    -- subtract this result from the course average and find their grades
    IF @total - @group IN (1, 2)
        THROW 50010, 'Blocked: this result can reveal the remaining students.', 1;

    SELECT COUNT(*) AS Students, CAST(AVG(Grade) AS DECIMAL(5,2)) AS AverageGrade
    FROM #g
    WHERE @Department IS NULL OR Department = @Department;
END
GO

---------------- 4) Flow control ----------------
-- Copying data: the destination level must not be lower than the source
IF OBJECT_ID('ATTENDANCE_ARCHIVE', 'U') IS NULL
    CREATE TABLE ATTENDANCE_ARCHIVE (
        ArchiveID      INT IDENTITY PRIMARY KEY,
        StudentID      INT NOT NULL,
        CourseID       INT NOT NULL,
        SessionDate    DATE NOT NULL,
        Status         NVARCHAR(10) NOT NULL,
        Classification TINYINT NOT NULL CHECK (Classification BETWEEN 0 AND 3)
    );
GO

-- The archive holds Secret data: no direct access for anyone.
-- The procedure below still works through ownership chaining.
DENY SELECT, INSERT, UPDATE, DELETE ON ATTENDANCE_ARCHIVE TO PUBLIC;
GO

CREATE OR ALTER PROCEDURE usp_sec_ArchiveAttendance
    @CourseID INT, @DestLevel TINYINT
AS
BEGIN
    SET NOCOUNT ON;
    IF ISNULL(IS_ROLEMEMBER('SRMS_Admin'), 0) = 0
        THROW 50003, 'Access denied.', 1;

    IF @DestLevel IS NULL OR @DestLevel > 3
        THROW 50013, 'Invalid destination level (0-3).', 1;

    DECLARE @SourceLevel TINYINT =
        (SELECT MAX(Classification) FROM ATTENDANCE WHERE CourseID = @CourseID);

    IF @SourceLevel IS NULL
        THROW 50012, 'No attendance for this course.', 1;
    IF @DestLevel < @SourceLevel
        THROW 50011, 'Flow control: cannot move data to a lower level.', 1;

    INSERT INTO ATTENDANCE_ARCHIVE (StudentID, CourseID, SessionDate, Status, Classification)
    SELECT StudentID, CourseID, SessionDate, Status, @DestLevel
    FROM ATTENDANCE
    WHERE CourseID = @CourseID;
END
GO

---------------- 5) Bonus: block export of Secret / Top Secret ----------------
-- The GUI must call this before any Save / Export / Print.
CREATE OR ALTER PROCEDURE usp_sec_CheckExport
    @DataName NVARCHAR(20)
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @Level TINYINT =
        CASE @DataName
            WHEN 'courses'    THEN 0
            WHEN 'students'   THEN (SELECT MAX(Classification) FROM STUDENT)
            WHEN 'grades'     THEN 2
            WHEN 'attendance' THEN 2
        END;

    -- unknown names are blocked too
    IF @Level IS NULL OR @Level >= 2
        THROW 50011, 'Export blocked: this data is classified Secret or higher.', 1;
END
GO

---------------- 6) Permissions ----------------
GRANT SELECT ON vw_TA_Students        TO SRMS_TA;
GRANT SELECT ON vw_TA_Attendance      TO SRMS_TA;
GRANT SELECT ON vw_Student_Profile    TO SRMS_Student;
GRANT SELECT ON vw_Student_Attendance TO SRMS_Student;

GRANT EXECUTE ON usp_sec_GradeStats        TO SRMS_Admin, SRMS_Instructor, SRMS_Student;
GRANT EXECUTE ON usp_sec_ArchiveAttendance TO SRMS_Admin;
GRANT EXECUTE ON usp_sec_CheckExport       TO SRMS_Admin, SRMS_Instructor, SRMS_TA, SRMS_Student, SRMS_Guest;

DENY EXECUTE ON usp_inf_PublishedGrades TO public;
GO

---------------- 7) Test cases (look at the LAST table) ----------------
-- Expected: 0 = works, 229 = permission denied, 50003 = role/course check,
--           50010 = inference blocked, 50011 = flow blocked,
--           50013 = invalid level
-- The tests run inside a transaction that is rolled back,
-- so ATTENDANCE_ARCHIVE stays clean after every run.
DECLARE @t TABLE (Id INT IDENTITY, UserName SYSNAME, Test NVARCHAR(60), Cmd NVARCHAR(300),
                  Expected INT, Actual INT);
INSERT INTO @t (UserName, Test, Cmd, Expected) VALUES
 ('mohanad',    'TA sees students of his course',   N'SELECT * FROM vw_TA_Students', 0),
 ('basmala',    'Student sees own profile',         N'SELECT * FROM vw_Student_Profile', 0),
 ('basmala',    'Student opens TA view',            N'SELECT * FROM vw_TA_Students', 229),
 ('basmala',    'Average of 4 students',            N'EXEC usp_sec_GradeStats 1', 0),
 ('basmala',    'Group of 3 leaves 1 outside',      N'EXEC usp_sec_GradeStats 1, N''Computer Science''', 50010),
 ('basmala',    'Group of 1 student',               N'EXEC usp_sec_GradeStats 1, N''Information Systems''', 50010),
 ('basmala',    'Student stats of other course',    N'EXEC usp_sec_GradeStats 2', 50003),
 ('dr.hala',    'Instructor stats of other course', N'EXEC usp_sec_GradeStats 1', 50003),
 ('dr.sameh',   'Instructor stats of own course',   N'EXEC usp_sec_GradeStats 1', 0),
 ('mohanad',    'TA cannot call grade stats',       N'EXEC usp_sec_GradeStats 1', 229),
 ('guest_user', 'Guest cannot call grade stats',    N'EXEC usp_sec_GradeStats 1', 229),
 ('basmala',    'Student calls usp_inf directly',   N'EXEC usp_inf_PublishedGrades 1', 229),
 ('admin',      'Copy Secret to Secret',            N'EXEC usp_sec_ArchiveAttendance 1, 2', 0),
 ('admin',      'Copy Secret to Confidential',      N'EXEC usp_sec_ArchiveAttendance 1, 1', 50011),
 ('admin',      'Archive with invalid level',       N'EXEC usp_sec_ArchiveAttendance 1, 5', 50013),
 ('mohanad',    'TA cannot archive',                N'EXEC usp_sec_ArchiveAttendance 1, 3', 229),
 ('basmala',    'Student reads archive table',      N'SELECT * FROM ATTENDANCE_ARCHIVE', 229),
 ('guest_user', 'Export public courses',            N'EXEC usp_sec_CheckExport N''courses''', 0),
 ('basmala',    'Export students (Confidential)',   N'EXEC usp_sec_CheckExport N''students''', 0),
 ('mohanad',    'Export attendance (Secret)',       N'EXEC usp_sec_CheckExport N''attendance''', 50011),
 ('guest_user', 'Export unknown name blocked',      N'EXEC usp_sec_CheckExport N''xyz''', 50011);

DECLARE @i INT = 1, @user SYSNAME, @cmd NVARCHAR(300), @err INT;

BEGIN TRANSACTION;
WHILE @i <= (SELECT COUNT(*) FROM @t)
BEGIN
    SELECT @user = UserName, @cmd = Cmd FROM @t WHERE Id = @i;
    SET @err = 0;
    EXECUTE AS USER = @user;
    BEGIN TRY EXEC sys.sp_executesql @cmd; END TRY
    BEGIN CATCH SET @err = ERROR_NUMBER(); END CATCH;
    REVERT;
    UPDATE @t SET Actual = @err WHERE Id = @i;
    SET @i += 1;
END
IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;

SELECT UserName, Test, Expected, Actual,
       CASE WHEN Expected = Actual THEN 'PASS' ELSE 'FAIL' END AS Result
FROM @t ORDER BY Id;
GO