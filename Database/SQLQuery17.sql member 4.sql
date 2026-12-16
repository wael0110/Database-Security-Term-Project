-- SRMS - Member 4 : MLS (Bell-LaPadula) + No Write Down
-- Run AFTER Member1, Member2 and Member3 scripts. Only adds new objects.
-- Levels: 0 = Unclassified, 1 = Confidential, 2 = Secret, 3 = Top Secret
-- Errors: 50020 = No Read Up, 50021 = No Write Down, 50022 = invalid input, 50023 = not found

USE SRMS;
GO

---------------- 1) Classification levels ----------------
IF OBJECT_ID('dbo.CLASSIFICATION_LEVELS', 'U') IS NULL
BEGIN
    CREATE TABLE CLASSIFICATION_LEVELS (LevelID TINYINT PRIMARY KEY, LevelName NVARCHAR(20) NOT NULL);
    INSERT INTO CLASSIFICATION_LEVELS VALUES (0,'Unclassified'),(1,'Confidential'),(2,'Secret'),(3,'Top Secret');
END
GO

---------------- 2) Clearance functions ----------------
-- Clearance of a user (unknown or inactive user = 0)
CREATE OR ALTER FUNCTION dbo.fn_GetUserClearance (@Username NVARCHAR(50))
RETURNS TINYINT
AS
BEGIN
    RETURN ISNULL((SELECT ClearanceLevel FROM dbo.USERS WHERE Username = @Username AND IsActive = 1), 0);
END
GO

-- Clearance of the user who runs the query
CREATE OR ALTER FUNCTION dbo.fn_CurrentClearance ()
RETURNS TINYINT
AS
BEGIN
    RETURN dbo.fn_GetUserClearance(USER_NAME());
END
GO

---------------- 3) Views: No Read Up ----------------
-- Each view shows only rows with Classification <= clearance of the caller
CREATE OR ALTER VIEW vw_MLS_Courses
AS
    SELECT CourseID, CourseCode, CourseName, Description, CreditHours, Classification
    FROM COURSE
    WHERE Classification <= dbo.fn_CurrentClearance();
GO

CREATE OR ALTER VIEW vw_MLS_Students
AS
    SELECT StudentID, FullName, Email, Department, Classification
    FROM STUDENT
    WHERE Classification <= dbo.fn_CurrentClearance();
GO

CREATE OR ALTER VIEW vw_MLS_Attendance
AS
    SELECT a.AttendanceID, a.StudentID, c.CourseCode, a.SessionDate, a.Status, a.Classification
    FROM ATTENDANCE a
    JOIN COURSE c ON c.CourseID = a.CourseID
    WHERE a.Classification <= dbo.fn_CurrentClearance()
      AND (ISNULL(IS_ROLEMEMBER('SRMS_Admin'), 0) = 1
           OR EXISTS (SELECT 1 FROM USERS u
                      WHERE u.Username = USER_NAME()
                        AND (u.UserID = c.TA_UserID OR u.InstructorID = c.InstructorID)));
GO

---------------- 4) Procedures: No Read Up on grades ----------------
-- Internal: decrypts the grades the given clearance may see (nobody can call it directly)
CREATE OR ALTER PROCEDURE usp_mls_ReadGrades
    @MaxLevel TINYINT
WITH EXECUTE AS OWNER
AS
BEGIN
    SET NOCOUNT ON;
    OPEN SYMMETRIC KEY SRMS_AES_Key DECRYPTION BY CERTIFICATE SRMS_Cert;
    SELECT g.GradeID, g.CourseID, s.FullName, c.CourseCode,
           CONVERT(DECIMAL(5,2), CONVERT(VARCHAR(10), DecryptByKey(g.GradeEnc))) AS Grade,
           g.Classification
    FROM GRADES g
    JOIN STUDENT s ON s.StudentID = g.StudentID
    JOIN COURSE  c ON c.CourseID  = g.CourseID
    WHERE g.Classification <= @MaxLevel;
    CLOSE SYMMETRIC KEY SRMS_AES_Key;
END
GO

-- Admin: all grades, Instructor: own courses. Rows above the clearance are removed.
-- If @GradeID is given and it is above the clearance, the request is rejected.
CREATE OR ALTER PROCEDURE usp_sec_GetGradesMLS
    @GradeID INT = NULL
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @IsAdmin INT = ISNULL(IS_ROLEMEMBER('SRMS_Admin'), 0),
            @IsInstructor INT = ISNULL(IS_ROLEMEMBER('SRMS_Instructor'), 0),
            @clr TINYINT = dbo.fn_CurrentClearance();

    IF @IsAdmin = 0 AND @IsInstructor = 0
        THROW 50003, 'Access denied.', 1;

    IF @GradeID IS NOT NULL AND (SELECT Classification FROM GRADES WHERE GradeID = @GradeID) > @clr
        THROW 50020, 'MLS violation (No Read Up): your clearance is lower than this record.', 1;

    CREATE TABLE #g (GradeID INT, CourseID INT, FullName NVARCHAR(100),
                     CourseCode NVARCHAR(10), Grade DECIMAL(5,2), Classification TINYINT);
    INSERT INTO #g EXEC usp_mls_ReadGrades @clr;

    SELECT g.*
    FROM #g g
    WHERE (@GradeID IS NULL OR g.GradeID = @GradeID)
      AND (@IsAdmin = 1
           OR EXISTS (SELECT 1 FROM COURSE c JOIN USERS u ON u.InstructorID = c.InstructorID
                      WHERE c.CourseID = g.CourseID AND u.Username = USER_NAME()));
END
GO

---------------- 5) No Write Down (bonus) ----------------
-- A user with a HIGHER clearance cannot write into a location with a LOWER classification.
-- COURSE (Unclassified) is the destination.
-- (Only needed if an older version of this script was run before)
DROP TRIGGER IF EXISTS trg_MLS_Grades;
DROP TRIGGER IF EXISTS trg_MLS_Attendance;
GO

CREATE OR ALTER PROCEDURE usp_sec_UpdateCourseInfo
    @CourseID INT, @PublicInfo NVARCHAR(MAX)
AS
BEGIN
    SET NOCOUNT ON;
    IF ISNULL(IS_ROLEMEMBER('SRMS_Admin'), 0) = 0
       AND NOT (ISNULL(IS_ROLEMEMBER('SRMS_Instructor'), 0) = 1 AND EXISTS (
            SELECT 1 FROM COURSE c JOIN USERS u ON u.InstructorID = c.InstructorID
            WHERE c.CourseID = @CourseID AND u.Username = USER_NAME()))
        THROW 50003, 'Access denied.', 1;

    DECLARE @dest TINYINT = (SELECT Classification FROM COURSE WHERE CourseID = @CourseID);
    IF @dest IS NULL
        THROW 50023, 'Course not found.', 1;
    IF dbo.fn_CurrentClearance() > @dest                    -- No Write Down
        THROW 50021, 'MLS violation (No Write Down): your clearance is higher than the destination classification.', 1;

    UPDATE COURSE SET PublicInfo = @PublicInfo WHERE CourseID = @CourseID;
END
GO

---------------- 6) Clearance / classification management (Admin only) ----------------
CREATE OR ALTER PROCEDURE usp_sec_SetUserClearance
    @UserID INT, @Clearance TINYINT
AS
BEGIN
    SET NOCOUNT ON;
    IF ISNULL(IS_ROLEMEMBER('SRMS_Admin'), 0) = 0
        THROW 50003, 'Access denied.', 1;
    IF @Clearance > 3
        THROW 50022, 'Invalid clearance level (0-3).', 1;

    UPDATE USERS SET ClearanceLevel = @Clearance WHERE UserID = @UserID AND Role <> 'Admin';
    IF @@ROWCOUNT = 0
        THROW 50023, 'User not found, or is an Admin.', 1;
END
GO

CREATE OR ALTER PROCEDURE usp_sec_SetClassification
    @TableName NVARCHAR(30), @RecordID INT, @Level TINYINT
AS
BEGIN
    SET NOCOUNT ON;
    IF ISNULL(IS_ROLEMEMBER('SRMS_Admin'), 0) = 0
        THROW 50003, 'Access denied.', 1;
    IF @Level > 3
        THROW 50022, 'Invalid classification level (0-3).', 1;

    IF @TableName = N'GRADES'
        UPDATE GRADES SET Classification = @Level WHERE GradeID = @RecordID;
    ELSE IF @TableName = N'ATTENDANCE'
        UPDATE ATTENDANCE SET Classification = @Level WHERE AttendanceID = @RecordID;
    ELSE IF @TableName = N'COURSE'
        UPDATE COURSE SET Classification = @Level WHERE CourseID = @RecordID;
    ELSE
        THROW 50022, 'Table must be GRADES, ATTENDANCE or COURSE.', 1;
END
GO

---------------- 7) Permissions ----------------
GRANT SELECT ON vw_MLS_Courses    TO SRMS_Admin, SRMS_Instructor, SRMS_TA, SRMS_Student, SRMS_Guest;
GRANT SELECT ON vw_MLS_Students   TO SRMS_Admin, SRMS_Instructor;
GRANT SELECT ON vw_MLS_Attendance TO SRMS_Admin, SRMS_Instructor, SRMS_TA;
GRANT EXECUTE ON dbo.fn_CurrentClearance TO SRMS_Admin, SRMS_Instructor, SRMS_TA, SRMS_Student, SRMS_Guest;

GRANT EXECUTE ON usp_sec_GetGradesMLS      TO SRMS_Admin, SRMS_Instructor;
GRANT EXECUTE ON usp_sec_UpdateCourseInfo  TO SRMS_Admin, SRMS_Instructor;
GRANT EXECUTE ON usp_sec_SetUserClearance  TO SRMS_Admin;
GRANT EXECUTE ON usp_sec_SetClassification TO SRMS_Admin;

DENY SELECT, INSERT, UPDATE, DELETE ON CLASSIFICATION_LEVELS TO PUBLIC;
DENY EXECUTE ON usp_mls_ReadGrades TO PUBLIC;       -- internal only
GO

---------------- 8) Test cases (look at the LAST table) ----------------
-- Expected: 0 = works, 229 = permission denied, 50003 = role check, 50020 = No Read Up,
--           50021 = No Write Down. Data is put back at the end.
DECLARE @s NVARCHAR(10) = CAST((SELECT UserID FROM USERS WHERE Username = 'dr.sameh') AS NVARCHAR(10));

DECLARE @t TABLE (Id INT IDENTITY, UserName SYSNAME, Test NVARCHAR(70), Cmd NVARCHAR(300),
                  Expected INT, Actual INT);
INSERT INTO @t (UserName, Test, Cmd, Expected) VALUES
 ('guest_user', 'Guest reads Unclassified courses',        N'SELECT * FROM vw_MLS_Courses', 0),
 ('guest_user', 'Guest opens students view',               N'SELECT * FROM vw_MLS_Students', 229),
 ('mohanad',    'TA calls grades procedure',               N'EXEC usp_sec_GetGradesMLS', 229),
 ('basmala',    'Student calls internal helper',           N'EXEC usp_mls_ReadGrades 3', 229),
 ('dr.sameh',   'Instructor (2) reads Secret grades',      N'EXEC usp_sec_GetGradesMLS', 0),
 ('admin',      'Admin lowers dr.sameh to 1',              N'EXEC usp_sec_SetUserClearance ' + @s + N', 1', 0),
 ('dr.sameh',   'Instructor (1) reads Secret grade',       N'EXEC usp_sec_GetGradesMLS 1', 50020),
 ('admin',      'Admin restores dr.sameh to 2',            N'EXEC usp_sec_SetUserClearance ' + @s + N', 2', 0),
 ('dr.sameh',   'Instructor (2) reads Secret grade',       N'EXEC usp_sec_GetGradesMLS 1', 0),
 ('dr.sameh',   'Instructor (2) writes to Unclassified',   N'EXEC usp_sec_UpdateCourseInfo 1, N''x''', 50021),
 ('admin',      'Admin (3) writes to Unclassified',        N'EXEC usp_sec_UpdateCourseInfo 1, N''x''', 50021),
 ('dr.hala',    'Instructor writes to other course',       N'EXEC usp_sec_UpdateCourseInfo 1, N''x''', 50003),
 ('admin',      'Admin lowers dr.sameh to 0',              N'EXEC usp_sec_SetUserClearance ' + @s + N', 0', 0),
 ('dr.sameh',   'Instructor (0) writes to Unclassified',   N'EXEC usp_sec_UpdateCourseInfo 1, N''Public syllabus''', 0),
 ('admin',      'Admin restores dr.sameh to 2',            N'EXEC usp_sec_SetUserClearance ' + @s + N', 2', 0),
 ('admin',      'Upgrade grade 1 to Top Secret',          N'EXEC usp_sec_SetClassification N''GRADES'', 1, 3', 0),
 ('dr.sameh',   'Instructor (2) reads Top Secret grade',   N'EXEC usp_sec_GetGradesMLS 1', 50020),
 ('admin',      'Admin puts grade 1 back to Secret',       N'EXEC usp_sec_SetClassification N''GRADES'', 1, 2', 0),
 ('basmala',    'Student changes a classification',        N'EXEC usp_sec_SetClassification N''GRADES'', 1, 0', 229),
 ('dr.sameh',   'Instructor raises own clearance',         N'EXEC usp_sec_SetUserClearance ' + @s + N', 3', 229);

DECLARE @i INT = 1, @user SYSNAME, @cmd NVARCHAR(300), @err INT;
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

UPDATE COURSE SET PublicInfo = NULL WHERE CourseID = 1;   -- put test data back

SELECT UserName, Test, Expected, Actual,
       CASE WHEN Expected = Actual THEN 'PASS' ELSE 'FAIL' END AS Result
FROM @t ORDER BY Id;
GO