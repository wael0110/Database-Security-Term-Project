/* SRMS - Grades management screen support
   Run in the SRMS database as a database owner/admin after taking a backup.
   The GUI must call only usp_sec_GetGradeRecords and usp_sec_SaveGrade.
*/
USE SRMS;
GO

CREATE OR ALTER PROCEDURE dbo.usp_GetGradeRecords_Internal
    @CallerName SYSNAME,
    @IsAdmin BIT
WITH EXECUTE AS OWNER
AS
BEGIN
    SET NOCOUNT ON;
    OPEN SYMMETRIC KEY SRMS_AES_Key DECRYPTION BY CERTIFICATE SRMS_Cert;

    SELECT
        g.GradeID,
        g.StudentID,
        s.FullName,
        g.CourseID,
        c.CourseCode,
        CONVERT(DECIMAL(5,2), CONVERT(VARCHAR(10), DecryptByKey(g.GradeEnc))) AS Grade,
        g.IsPublished,
        g.DateEntered
    FROM dbo.GRADES AS g
    INNER JOIN dbo.STUDENT AS s ON s.StudentID = g.StudentID
    INNER JOIN dbo.COURSE AS c ON c.CourseID = g.CourseID
    WHERE @IsAdmin = 1
       OR EXISTS (
            SELECT 1
            FROM dbo.USERS AS u
            WHERE u.Username = @CallerName
              AND u.InstructorID = c.InstructorID
       )
    ORDER BY c.CourseCode, s.FullName;

    CLOSE SYMMETRIC KEY SRMS_AES_Key;
END;
GO

CREATE OR ALTER PROCEDURE dbo.usp_sec_GetGradeRecords
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @CallerName SYSNAME = USER_NAME();
    DECLARE @IsAdmin BIT = CASE WHEN ISNULL(IS_ROLEMEMBER('SRMS_Admin'), 0) = 1 THEN 1 ELSE 0 END;
    DECLARE @IsInstructor BIT = CASE WHEN ISNULL(IS_ROLEMEMBER('SRMS_Instructor'), 0) = 1 THEN 1 ELSE 0 END;

    IF @IsAdmin = 0 AND @IsInstructor = 0
        THROW 50003, 'Access denied.', 1;

    EXEC dbo.usp_GetGradeRecords_Internal @CallerName, @IsAdmin;
END;
GO

GRANT EXECUTE ON dbo.usp_sec_GetGradeRecords TO SRMS_Admin, SRMS_Instructor;
DENY EXECUTE ON dbo.usp_GetGradeRecords_Internal TO public;
GO
