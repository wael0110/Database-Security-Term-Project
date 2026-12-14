USE master;
GO
IF DB_ID('SRMS') IS NOT NULL
BEGIN
    THROW 50000, 'SRMS already exists. This script will not delete or overwrite it. Back up the database and use a separate migration script for changes.', 1;
END
GO
CREATE DATABASE SRMS;
GO
USE SRMS;
GO

-- 2) Tables
-- Classification: 0 = Unclassified, 1 = Confidential, 2 = Secret, 3 = Top Secret

CREATE TABLE STUDENT (
    StudentID        INT IDENTITY PRIMARY KEY,
    StudentNumberEnc VARBINARY(256) NOT NULL,   -- encrypted
    FullName         NVARCHAR(100)  NOT NULL,
    Email            NVARCHAR(100)  NOT NULL UNIQUE,
    DOB              DATE           NULL,
    PhoneEnc         VARBINARY(256) NULL,       -- encrypted
    Department       NVARCHAR(50)   NULL,
    Classification   TINYINT NOT NULL DEFAULT 1 CHECK (Classification BETWEEN 0 AND 3)
);

CREATE TABLE INSTRUCTOR (
    InstructorID   INT IDENTITY PRIMARY KEY,
    FullName       NVARCHAR(100)  NOT NULL,
    Email          NVARCHAR(100)  NOT NULL UNIQUE,
    PhoneEnc       VARBINARY(256) NULL,         -- encrypted
    Department     NVARCHAR(50)   NULL,
    Classification TINYINT NOT NULL DEFAULT 1 CHECK (Classification BETWEEN 0 AND 3)
);

CREATE TABLE USERS (
    UserID         INT IDENTITY PRIMARY KEY,
    Username       NVARCHAR(50)  NOT NULL UNIQUE,
    PasswordHash   VARBINARY(64) NOT NULL,      -- salted SHA2_512 hash
    PasswordSalt   VARBINARY(32) NOT NULL,
    Role           NVARCHAR(20)  NOT NULL CHECK (Role IN ('Admin','Instructor','TA','Student','Guest')),
    ClearanceLevel TINYINT NOT NULL CHECK (ClearanceLevel BETWEEN 0 AND 3),
    StudentID      INT NULL REFERENCES STUDENT(StudentID),
    InstructorID   INT NULL REFERENCES INSTRUCTOR(InstructorID),
    IsActive       BIT NOT NULL DEFAULT 1
);

CREATE TABLE COURSE (
    CourseID       INT IDENTITY PRIMARY KEY,
    CourseCode     NVARCHAR(10)  NOT NULL UNIQUE,
    CourseName     NVARCHAR(100) NOT NULL,
    Description    NVARCHAR(300) NULL,
    PublicInfo     NVARCHAR(MAX) NULL,
    CreditHours    TINYINT NOT NULL DEFAULT 3 CHECK (CreditHours BETWEEN 1 AND 6),
    InstructorID   INT NULL REFERENCES INSTRUCTOR(InstructorID),
    TA_UserID      INT NULL REFERENCES USERS(UserID),
    Classification TINYINT NOT NULL DEFAULT 0 CHECK (Classification BETWEEN 0 AND 3)
);

CREATE TABLE GRADES (
    GradeID        INT IDENTITY PRIMARY KEY,
    StudentID      INT NOT NULL REFERENCES STUDENT(StudentID),
    CourseID       INT NOT NULL REFERENCES COURSE(CourseID),
    GradeEnc       VARBINARY(256) NOT NULL,     -- encrypted
    DateEntered    DATETIME2(0) NOT NULL CONSTRAINT DF_GRADES_DateEntered DEFAULT SYSUTCDATETIME(),
    IsPublished    BIT NOT NULL DEFAULT 0,
    Classification TINYINT NOT NULL DEFAULT 2 CHECK (Classification BETWEEN 0 AND 3),
    UNIQUE (StudentID, CourseID)
);

CREATE TABLE ATTENDANCE (
    AttendanceID   INT IDENTITY PRIMARY KEY,
    StudentID      INT NOT NULL REFERENCES STUDENT(StudentID),
    CourseID       INT NOT NULL REFERENCES COURSE(CourseID),
    SessionDate    DATE NOT NULL,
    Status         NVARCHAR(10) NOT NULL CHECK (Status IN ('Present','Absent','Late')),
    Classification TINYINT NOT NULL DEFAULT 2 CHECK (Classification BETWEEN 0 AND 3),
    UNIQUE (StudentID, CourseID, SessionDate)
);
GO

-- 3) Encryption keys (AES-256)
-- IMPORTANT: replace this placeholder with a strong secret stored outside source control.
CREATE MASTER KEY ENCRYPTION BY PASSWORD = '1234';
CREATE CERTIFICATE SRMS_Cert WITH SUBJECT = 'SRMS Encryption Certificate';
CREATE SYMMETRIC KEY SRMS_AES_Key WITH ALGORITHM = AES_256 ENCRYPTION BY CERTIFICATE SRMS_Cert;
GO

-- 4) Stored procedures (encrypt on insert, decrypt on select)

CREATE PROCEDURE usp_AddStudent
    @StudentNumber VARCHAR(20), @FullName NVARCHAR(100), @Email NVARCHAR(100),
    @Phone VARCHAR(20), @Department NVARCHAR(50), @DOB DATE = NULL
WITH EXECUTE AS OWNER
AS
BEGIN
    OPEN SYMMETRIC KEY SRMS_AES_Key DECRYPTION BY CERTIFICATE SRMS_Cert;
    INSERT INTO STUDENT (StudentNumberEnc, FullName, Email, PhoneEnc, Department, DOB)
    VALUES (EncryptByKey(Key_GUID('SRMS_AES_Key'), @StudentNumber), @FullName, @Email,
            EncryptByKey(Key_GUID('SRMS_AES_Key'), @Phone), @Department, @DOB);
    CLOSE SYMMETRIC KEY SRMS_AES_Key;
END
GO

CREATE PROCEDURE usp_GetStudents
WITH EXECUTE AS OWNER
AS
BEGIN
    OPEN SYMMETRIC KEY SRMS_AES_Key DECRYPTION BY CERTIFICATE SRMS_Cert;
    SELECT StudentID,
           CONVERT(VARCHAR(20), DecryptByKey(StudentNumberEnc)) AS StudentNumber,
           FullName, Email,
           CONVERT(VARCHAR(20), DecryptByKey(PhoneEnc)) AS Phone,
           Department
    FROM STUDENT;
    CLOSE SYMMETRIC KEY SRMS_AES_Key;
END
GO

CREATE PROCEDURE usp_AddInstructor
    @FullName NVARCHAR(100), @Email NVARCHAR(100), @Phone VARCHAR(20), @Department NVARCHAR(50)
WITH EXECUTE AS OWNER
AS
BEGIN
    OPEN SYMMETRIC KEY SRMS_AES_Key DECRYPTION BY CERTIFICATE SRMS_Cert;
    INSERT INTO INSTRUCTOR (FullName, Email, PhoneEnc, Department)
    VALUES (@FullName, @Email, EncryptByKey(Key_GUID('SRMS_AES_Key'), @Phone), @Department);
    CLOSE SYMMETRIC KEY SRMS_AES_Key;
END
GO

CREATE PROCEDURE usp_SaveGrade
    @StudentID INT, @CourseID INT, @Grade DECIMAL(5,2), @IsPublished BIT = 0
WITH EXECUTE AS OWNER
AS
BEGIN
    IF @Grade < 0 OR @Grade > 100
        THROW 50001, 'Grade must be between 0 and 100.', 1;

    OPEN SYMMETRIC KEY SRMS_AES_Key DECRYPTION BY CERTIFICATE SRMS_Cert;
    IF EXISTS (SELECT 1 FROM GRADES WHERE StudentID = @StudentID AND CourseID = @CourseID)
        UPDATE GRADES
        SET GradeEnc = EncryptByKey(Key_GUID('SRMS_AES_Key'), CONVERT(VARCHAR(10), @Grade)),
            IsPublished = @IsPublished
        WHERE StudentID = @StudentID AND CourseID = @CourseID;
    ELSE
        INSERT INTO GRADES (StudentID, CourseID, GradeEnc, IsPublished)
        VALUES (@StudentID, @CourseID,
                EncryptByKey(Key_GUID('SRMS_AES_Key'), CONVERT(VARCHAR(10), @Grade)), @IsPublished);
    CLOSE SYMMETRIC KEY SRMS_AES_Key;
END
GO

CREATE PROCEDURE usp_GetGrades
    @StudentID INT = NULL, @PublishedOnly BIT = 0
WITH EXECUTE AS OWNER
AS
BEGIN
    OPEN SYMMETRIC KEY SRMS_AES_Key DECRYPTION BY CERTIFICATE SRMS_Cert;
    SELECT s.FullName, c.CourseCode,
           CONVERT(DECIMAL(5,2), CONVERT(VARCHAR(10), DecryptByKey(g.GradeEnc))) AS Grade,
           g.IsPublished
    FROM GRADES g
    JOIN STUDENT s ON s.StudentID = g.StudentID
    JOIN COURSE  c ON c.CourseID  = g.CourseID
    WHERE (@StudentID IS NULL OR g.StudentID = @StudentID)
      AND (@PublishedOnly = 0 OR g.IsPublished = 1);
    CLOSE SYMMETRIC KEY SRMS_AES_Key;
END
GO

-- Passwords are hashed with a random salt (not stored as plain text)
CREATE PROCEDURE usp_CreateUser
    @Username NVARCHAR(50), @Password NVARCHAR(128), @Role NVARCHAR(20), @Clearance TINYINT,
    @StudentID INT = NULL, @InstructorID INT = NULL
AS
BEGIN
    DECLARE @Salt VARBINARY(32) = CRYPT_GEN_RANDOM(32);
    INSERT INTO USERS (Username, PasswordHash, PasswordSalt, Role, ClearanceLevel, StudentID, InstructorID)
    VALUES (@Username, HASHBYTES('SHA2_512', @Salt + CAST(@Password AS VARBINARY(256))),
            @Salt, @Role, @Clearance, @StudentID, @InstructorID);
END
GO

CREATE PROCEDURE usp_Login
    @Username NVARCHAR(50), @Password NVARCHAR(128)
AS
BEGIN
    SELECT UserID, Username, Role, ClearanceLevel
    FROM USERS
    WHERE Username = @Username AND IsActive = 1
      AND PasswordHash = HASHBYTES('SHA2_512', PasswordSalt + CAST(@Password AS VARBINARY(256)));
END
GO

-- 5) Sample data
EXEC usp_AddInstructor 'Dr. Sameh Ali', 'sameh.ali@uni.edu', '01001234567', 'Computer Science';
EXEC usp_AddInstructor 'Dr. Hala Mostafa', 'hala.mostafa@uni.edu', '01112345678', 'Information Systems';

EXEC usp_AddStudent '20230001', 'Basmala', 'basmala@uni.edu', '01011111111', 'Computer Science';
EXEC usp_AddStudent '20230002', 'Ahmed',   'ahmed@uni.edu',   '01022222222', 'Computer Science';
EXEC usp_AddStudent '20230003', 'Mohamed', 'mohamed@uni.edu', '01033333333', 'Information Systems';
EXEC usp_AddStudent '20230004', 'Dema',    'dema@uni.edu',    '01044444444', 'Computer Science';
EXEC usp_AddStudent '20230005', 'Mohanad', 'mohanad@uni.edu', '01055555555', 'Information Systems';

EXEC usp_CreateUser 'admin',    'Admin@2026',   'Admin',      3;
EXEC usp_CreateUser 'dr.sameh', 'Instr@2026',   'Instructor', 2, NULL, 1;
EXEC usp_CreateUser 'dr.hala',  'Instr@2026',   'Instructor', 2, NULL, 2;
EXEC usp_CreateUser 'basmala',  'Student@2026', 'Student',    1, 1;
EXEC usp_CreateUser 'ahmed',    'Student@2026', 'Student',    1, 2;
EXEC usp_CreateUser 'mohamed',  'Student@2026', 'Student',    1, 3;
EXEC usp_CreateUser 'dema',     'Student@2026', 'Student',    1, 4;
EXEC usp_CreateUser 'mohanad',  'TaUser@2026',  'TA',         2, 5;
EXEC usp_CreateUser 'guest',    'Guest@2026',   'Guest',      0;

INSERT INTO COURSE (CourseCode, CourseName, Description, InstructorID, TA_UserID) VALUES
('CS301', 'Database Security', 'Access control, MLS and encryption.', 1, 8),
('CS302', 'Computer Networks', 'Protocols and routing.',             1, NULL),
('IS201', 'Systems Analysis',  'Requirements and modelling.',         2, NULL);

-- Grades: 1 = Basmala, 2 = Ahmed, 3 = Mohamed, 4 = Dema
EXEC usp_SaveGrade 1, 1, 92, 1;
EXEC usp_SaveGrade 2, 1, 85, 1;
EXEC usp_SaveGrade 3, 1, 74, 1;
EXEC usp_SaveGrade 4, 1, 88, 1;
EXEC usp_SaveGrade 1, 2, 79, 0;
EXEC usp_SaveGrade 2, 2, 90, 0;
EXEC usp_SaveGrade 3, 2, 66, 0;
EXEC usp_SaveGrade 2, 3, 81, 1;
EXEC usp_SaveGrade 3, 3, 95, 1;
EXEC usp_SaveGrade 4, 3, 70, 1;

INSERT INTO ATTENDANCE (StudentID, CourseID, SessionDate, Status) VALUES
(1, 1, '2026-10-04', 'Present'), (2, 1, '2026-10-04', 'Present'),
(3, 1, '2026-10-04', 'Absent'),  (4, 1, '2026-10-04', 'Late'),
(1, 1, '2026-10-11', 'Present'), (2, 1, '2026-10-11', 'Absent'),
(3, 1, '2026-10-11', 'Present'), (4, 1, '2026-10-11', 'Present'),
(2, 3, '2026-10-05', 'Present'), (3, 3, '2026-10-05', 'Present'),
(4, 3, '2026-10-05', 'Late');
GO

-- 6) Tests
-- Raw data is encrypted (shows 0x...)
SELECT StudentID, FullName, StudentNumberEnc, PhoneEnc FROM STUDENT;
SELECT GradeID, StudentID, CourseID, GradeEnc FROM GRADES;

-- Without opening the key, decryption returns NULL
SELECT GradeID, CONVERT(VARCHAR(10), DecryptByKey(GradeEnc)) AS GradeWithoutKey FROM GRADES;

-- Through the procedures the data is readable
EXEC usp_GetStudents;
EXEC usp_GetGrades;
EXEC usp_GetGrades @StudentID = 1, @PublishedOnly = 1;   -- what Basmala can see

-- Passwords are hashed (same password, different hash)
SELECT Username, Role, PasswordSalt, PasswordHash FROM USERS WHERE Role = 'Student';

-- Login: correct password returns the user, wrong password returns nothing
EXEC usp_Login 'basmala', 'Student@2026';
EXEC usp_Login 'basmala', 'wrong';

-- Invalid data is rejected
BEGIN TRY EXEC usp_SaveGrade 1, 1, 150; END TRY
BEGIN CATCH PRINT 'PASS: ' + ERROR_MESSAGE(); END CATCH;

BEGIN TRY INSERT INTO USERS (Username, PasswordHash, PasswordSalt, Role, ClearanceLevel)
          VALUES ('hacker', 0x00, 0x00, 'SuperUser', 3); END TRY
BEGIN CATCH PRINT 'PASS: ' + ERROR_MESSAGE(); END CATCH;
GO

-- 7) Backup (.bak) - saved in SQL Server's default Backup folder
USE master;
GO
BACKUP DATABASE SRMS TO DISK = 'SRMS.bak' WITH COPY_ONLY, NAME = 'SRMS Full Backup';
GO
-- Shows where SRMS.bak was saved
SELECT TOP 1 m.physical_device_name AS BackupFile
FROM msdb.dbo.backupset b
JOIN msdb.dbo.backupmediafamily m ON m.media_set_id = b.media_set_id
WHERE b.database_name = 'SRMS'
ORDER BY b.backup_finish_date DESC;
GO

-- Restore on another PC:
-- RESTORE DATABASE SRMS FROM DISK = 'C:\path\SRMS.bak' WITH REPLACE;
-- USE SRMS;
-- OPEN MASTER KEY DECRYPTION BY PASSWORD = 'REPLACE_WITH_A_STRONG_UNIQUE_SECRET_BEFORE_EXECUTION';
-- ALTER MASTER KEY ADD ENCRYPTION BY SERVICE MASTER KEY;

-- SECURITY NOTES:
-- 1) Passwords are one-way hashed, not reversibly encrypted; this is the appropriate authentication design.
-- 2) Never commit the master-key password or real test passwords to a public repository.
-- 3) This script refuses to recreate an existing SRMS database. Schema changes to an existing DB
--    must be applied as reviewed ALTER TABLE migrations after a verified backup.
