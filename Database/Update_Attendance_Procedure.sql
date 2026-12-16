USE SRMS;
GO

-- Expose CourseID to the GUI (it is kept hidden in the grid).
CREATE OR ALTER PROCEDURE dbo.usp_sec_GetAttendance
AS
BEGIN
    SET NOCOUNT ON;
    DECLARE @IsAdmin INT = ISNULL(IS_ROLEMEMBER('SRMS_Admin'), 0),
            @IsTA INT = ISNULL(IS_ROLEMEMBER('SRMS_TA'), 0),
            @IsInstructor INT = ISNULL(IS_ROLEMEMBER('SRMS_Instructor'), 0);

    IF @IsAdmin = 0 AND @IsTA = 0 AND @IsInstructor = 0
        THROW 50003, 'Access denied.', 1;

    SELECT a.StudentID, s.FullName, c.CourseCode, a.SessionDate, a.Status, a.CourseID
    FROM dbo.ATTENDANCE AS a
    JOIN dbo.STUDENT AS s ON s.StudentID = a.StudentID
    JOIN dbo.COURSE AS c ON c.CourseID = a.CourseID
    LEFT JOIN dbo.USERS AS u ON u.Username = USER_NAME()
    WHERE @IsAdmin = 1
       OR (@IsTA = 1 AND c.TA_UserID = u.UserID)
       OR (@IsInstructor = 1 AND c.InstructorID = u.InstructorID);
END;
GO

-- The existing save procedure performs insert/update and enforces course assignment.
-- Ensure the Instructor role can invoke it; the procedure itself validates the caller.
GRANT EXECUTE ON dbo.usp_sec_GetAttendance TO SRMS_Admin, SRMS_Instructor, SRMS_TA;
GRANT EXECUTE ON dbo.usp_sec_SaveAttendance TO SRMS_Admin, SRMS_Instructor, SRMS_TA;
GO
