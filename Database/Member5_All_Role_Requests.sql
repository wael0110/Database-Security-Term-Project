USE SRMS;
GO
CREATE OR ALTER PROCEDURE dbo.usp_sec_GetAllRoleRequests
AS
BEGIN
    SET NOCOUNT ON;
    IF IS_ROLEMEMBER('SRMS_Admin') <> 1
        THROW 51020, 'Access denied. Admin role required.', 1;

    SELECT
        rr.RequestID,
        u.Username,
        u.Role AS CurrentRole,
        rr.RequestedRole,
        rr.Reason,
        rr.RequestDate,
        rr.Status
    FROM dbo.ROLE_REQUESTS AS rr
    INNER JOIN dbo.USERS AS u ON u.UserID = rr.UserID
    ORDER BY rr.RequestID DESC;
END;
GO
GRANT EXECUTE ON dbo.usp_sec_GetAllRoleRequests TO SRMS_Admin;
GO




